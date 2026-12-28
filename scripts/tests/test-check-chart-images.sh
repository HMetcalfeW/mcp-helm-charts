#!/usr/bin/env bash
# Tests for scripts/check-chart-images.sh, on fake charts with a stub trivy and docker (needs ruby and jq).
# CHECKER=/path runs them against another copy, which needs list-chart-images.sh beside it.
# shellcheck disable=SC2016 # the stub bodies are literal, and each row's change is eval'd inside its fixture
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
checker="${CHECKER:-$repo/scripts/check-chart-images.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/check-chart-images.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# sha N: a digest
sha() { printf 'sha256:%064d' "$1"; }

server="example/server:1.0.0@$(sha 1)"
tool="ghcr.io/example/tool:3.1@$(sha 3)"
helper="registry.example.com:5000/a/b/helper:v2-uvx@$(sha 2)"

# Both stubs log their call. trivy prints each line "SEVERITY ID IMAGE" of the file findings that is of a
# severity asked for and whose ID the ignore file does not name, and exits with --exit-code if it printed
# one. It exits 1 on a line "SEVERITIES IMAGE" of the file broken. Which paths and dates an entry covers is
# Trivy's own work, which no stub can show. docker prints registry/<tag> for the tag, with / and : as _,
# then exits with registry/<tag>.status if there is one.
mkdir "$tmp/bin"
cat >"$tmp/bin/trivy" <<'STUB'
#!/usr/bin/env bash
printf 'trivy %s\n' "$*" >>calls
image="${!#}" severity='' ignore='' code=0 found=0
while (($#)); do
  case $1 in
    --severity) severity=$2 ;;
    --ignorefile) ignore=$2 ;;
    --exit-code) code=$2 ;;
  esac
  shift
done
if grep -qxF -- "$severity $image" broken; then
  echo 'FATAL the stub trivy fails' >&2
  exit 1
fi
while read -r level id at; do
  [[ $at == "$image" && ",$severity," == *",$level,"* ]] || continue
  [[ -z $ignore ]] || ! grep -qw -- "$id" "$ignore" || continue
  echo "finding $level $id $at"
  found=1
done <findings
((found == 0)) || exit "$code"
STUB
cat >"$tmp/bin/docker" <<'STUB'
#!/usr/bin/env bash
printf 'docker %s\n' "$*" >>calls
[[ $# == 6 && "$1 $2 $3 $5 $6" == 'buildx imagetools inspect --format {{json .Manifest}}' ]] || exit 9
entry="registry/$(tr '/:' '__' <<<"$4")"
[[ -f $entry ]] || { echo "ERROR: $4: not found" >&2; exit 1; }
cat "$entry"
[[ ! -f $entry.status ]] || exit "$(<"$entry.status")"
STUB
chmod +x "$tmp/bin/trivy" "$tmp/bin/docker"

# chart DIR TYPE [IMAGE_NAME IMAGE]...: write charts/DIR/Chart.yaml
chart() {
  local dir="$1" type="$2"
  shift 2
  mkdir -p "charts/$dir"
  {
    printf 'name: %s\ntype: %s\n' "$dir" "$type"
    if (($#)); then
      printf 'annotations:\n  artifacthub.io/images: |\n'
      while (($#)); do
        printf '    - name: %s\n      image: %s\n' "$1" "$2"
        shift 2
      done
    fi
  } >"charts/$dir/Chart.yaml"
}
# answer TAG TEXT [STATUS]: what the stub docker says about a tag
answer() {
  local entry
  entry="registry/$(tr '/:' '__' <<<"$1")"
  printf '%s\n' "$2" >"$entry"
  [[ -z ${3:-} ]] || echo "$3" >"$entry.status"
}
manifest() { printf '{"mediaType":"application/vnd.oci.image.index.v1+json","digest":"%s"}' "$1"; }
forget() { rm "registry/$(tr '/:' '__' <<<"$1")"; }

exceptions=.github/image-scan-exceptions.yaml
# except ENTRY...: write the exceptions file, one flow mapping for each entry
except() {
  printf 'vulnerabilities:\n' >"$exceptions"
  printf -- '  - %s\n' "$@" >>"$exceptions"
}
# days N: the date N days from today, UTC
days() { ruby -rdate -e 'puts Time.now.utc.to_date + Integer(ARGV[0])' -- "$1"; }

# row STATUS WANT_CALLS CHANGE [ARG...]: apply CHANGE to a tree whose images all pass, run with ARG, then
# expect STATUS and exactly WANT_CALLS. says and silent then check the output of that run.
row() {
  local status="$1" calls="$2" change="$3" got=0 made ref
  shift 3
  run="${change} $*"
  cd "$tmp"
  rm -rf work
  mkdir -p work/registry work/.github
  cd work
  : >calls
  : >findings
  : >broken
  : >"$exceptions"
  chart common library
  chart demo application server "$server" helm-test "$helper"
  chart other application tool "$tool" helm-test "$helper"
  for ref in "$server" "$tool" "$helper"; do
    answer "${ref%@*}" "$(manifest "${ref#*@}")"
  done
  eval "$change"
  PATH="${run_path:-$tmp/bin:$PATH}" "$BASH" "${run_checker:-$checker}" "$@" >"$tmp/out" 2>&1 || got=$?
  out="$(<"$tmp/out")"
  made="$(<calls)"
  if [[ $got != "$status" || $made != "$calls" ]]; then
    echo "FAIL ${run}: want ${status} calls '${calls}'; got ${got}: calls '${made}' output '${out}'"
    failures=$((failures + 1))
  fi
}
says() {
  if [[ $out != *"$1"* ]]; then
    echo "FAIL ${run}: the output lacks '$1': '${out}'"
    failures=$((failures + 1))
  fi
}
silent() {
  if [[ $out == *"$1"* ]]; then
    echo "FAIL ${run}: the output has '$1': '${out}'"
    failures=$((failures + 1))
  fi
}

nl=$'\n'
query='image --image-src remote --scanners vuln --ignore-unfixed'
list="$query --severity HIGH,CRITICAL --ignorefile "
decide="$query --severity CRITICAL --ignorefile $exceptions --exit-code 3"
# each image once, though two charts list the helper; by digest, the tag dropped and the port kept
server_at="example/server@$(sha 1)"
tool_at="ghcr.io/example/tool@$(sha 3)"
helper_at="registry.example.com:5000/a/b/helper@$(sha 2)"
calls_for() { printf 'trivy %s %s\ntrivy %s %s' "$list" "$1" "$decide" "$1"; }
scans="$(calls_for "$server_at")${nl}$(calls_for "$tool_at")${nl}$(calls_for "$helper_at")"
inspect() { printf "docker buildx imagetools inspect %s --format {{json .Manifest}}" "${1%@*}"; }
lookups="$(inspect "$server")${nl}$(inspect "$tool")${nl}$(inspect "$helper")"
# count WANT TEXT: that many lines of the output are TEXT
count() {
  local got
  got="$(grep -cxF -- "$2" <<<"$out" || true)"
  if [[ $got != "$1" ]]; then
    echo "FAIL ${run}: want $1 lines '$2', got ${got}: '${out}'"
    failures=$((failures + 1))
  fi
}

# ── scan ──
row 0 "$scans" ':' scan charts
silent '::error::'
row 0 "$scans" ':' scan # ./charts

# a HIGH one is printed and does not fail
row 0 "$scans" 'echo "HIGH CVE-1 $server_at" >findings' scan charts
count 1 "finding HIGH CVE-1 $server_at"
silent '::error::'

# a CRITICAL one fails its image, and the line says how to see it
row 1 "$scans" 'printf "CRITICAL CVE-2 %s\n" "$server_at" "$helper_at" >findings' scan charts
count 2 "finding CRITICAL CVE-2 $server_at"
says "::error::$server has a CRITICAL vulnerability with a fix and no exception; show it with: trivy $decide $server_at"
says "::error::$helper has a CRITICAL"
silent "::error::$tool"
silent 'Trivy failed'
for image in "$server_at" "$tool_at" "$helper_at"; do
  row 1 "$scans" "echo 'CRITICAL CVE-2 $image' >findings" scan charts
  says '::error::'
done

# an excepted one passes, and the list still shows it
entry="{id: CVE-2, paths: [a/package.json], statement: why, expired_at: $(days 30)}"
row 0 "$scans" 'except "$entry"; echo "CRITICAL CVE-2 $server_at" >findings' scan charts
count 1 "finding CRITICAL CVE-2 $server_at"
silent '::error::'
row 1 "$scans" 'except "$entry"; echo "CRITICAL CVE-3 $server_at" >findings' scan charts
says "::error::$server has a CRITICAL"

# a Trivy that fails in either run fails its image, and the others are still scanned
for severities in HIGH,CRITICAL CRITICAL; do
  row 1 "$scans" "echo '$severities $server_at' >broken" scan charts
  says "::error::$server: Trivy failed; see its output with: trivy $decide $server_at"
  silent 'has a CRITICAL'
  silent "::error::$tool"
  silent "::error::$helper"
done
row 1 "$scans" 'echo "HIGH,CRITICAL $server_at" >broken; echo "CRITICAL CVE-2 $server_at" >findings' scan charts
says "::error::$server has a CRITICAL"
says "::error::$server: Trivy failed"

# ── the exceptions ──
# the file of this repository passes the check; its dates only come nearer, so this holds on any later day
row 0 "$scans" 'cp "$repo/$exceptions" "$exceptions"' scan charts
for text in '' '# nothing' 'vulnerabilities: []'; do
  row 0 "$scans" "echo '$text' >'$exceptions'" scan charts
done
for date in "$(days 90)" "$(days 0)" 2020-01-01; do
  row 0 "$scans" "except '{id: CVE-2, paths: [a], statement: why, expired_at: $date}'" scan charts
done

# refused: no image is scanned
refused() { # CHANGE MESSAGE
  row 1 '' "$1" scan charts
  says "check-chart-images: $exceptions: $2"
}
soon="expired_at: $(days 30)"
refused 'rm "$exceptions"' 'not found'
refused 'echo "a: [" >"$exceptions"' 'cannot be read as YAML'
for text in '- id: CVE-2' 'misconfigurations: []' 'vulnerabilities: {}' 'vulnerabilities:'; do
  refused "echo '$text' >'$exceptions'" 'must hold vulnerabilities'
done
refused 'except CVE-2' 'entry "CVE-2" is not a mapping'
refused "except '{paths: [a], statement: why, $soon}'" 'entry {'
says 'lacks an id'
for paths in '' 'paths: [],' 'paths: a,' 'paths: [""],' 'path: [a],'; do
  refused "except '{id: CVE-2, $paths statement: why, $soon}'" 'CVE-2 lacks paths'
done
for path in '**' 'usr/*/package.json' 'a?' 'a[b]' '{a,b}'; do
  refused "except '{id: CVE-2, paths: [a, \"$path\"], statement: why, $soon}'" 'CVE-2 has a path with a wildcard'
done
for statement in '' 'statement: " ",'; do
  refused "except '{id: CVE-2, paths: [a], $statement $soon}'" 'CVE-2 lacks a statement'
done
for date in '' ", expired_at: \"$(days 30)\"" ', expired_at: soon' ', expired_at: 2027-02-30' ", expires_at: $(days 30)"; do
  refused "except '{id: CVE-2, paths: [a], statement: why$date}'" 'CVE-2 lacks an expired_at date'
done
refused "except '{id: CVE-2, paths: [a], statement: why, expired_at: 2027-03-01 10:00:00}'" 'cannot be read as YAML'
late="$(days 91)"
refused "except '{id: CVE-2, paths: [a], statement: why, expired_at: $late}'" \
  "CVE-2 expires on $late, more than 90 days ahead"
# every entry is checked, not only the first
refused 'except "$entry" "{id: CVE-4, paths: [a], statement: why}"' 'CVE-4 lacks an expired_at date'

# ── pins ──
row 0 "$lookups" ':' pins charts
says "example/server:1.0.0 is still $(sha 1)"
silent '::error::'
row 0 "$lookups" ':' pins
# pins reads no exceptions
row 0 "$lookups" 'rm "$exceptions"' pins charts

row 1 "$lookups" 'answer "${server%@*}" "$(manifest "$(sha 9)")"' pins charts
says "::error::example/server:1.0.0 is now $(sha 9), not the pinned $(sha 1)"
says "ghcr.io/example/tool:3.1 is still $(sha 3)"
row 1 "$lookups" 'answer "${helper%@*}" "$(manifest "$(sha 9)")"' pins charts
says "::error::registry.example.com:5000/a/b/helper:v2-uvx is now $(sha 9)"

row 1 "$lookups" 'forget "${server%@*}"' pins charts
says '::error::example/server:1.0.0: the registry lookup failed'
silent 'is now'
says "ghcr.io/example/tool:3.1 is still $(sha 3)"
# a lookup that fails after it printed the pinned digest
row 1 "$lookups" 'answer "${server%@*}" "$(manifest "$(sha 1)")" 1' pins charts
says '::error::example/server:1.0.0: the registry lookup failed'

# two of the three fail, for different reasons
row 1 "$lookups" 'answer "${server%@*}" "$(manifest "$(sha 9)")"; forget "${helper%@*}"' pins charts
says '::error::example/server:1.0.0 is now'
says '::error::registry.example.com:5000/a/b/helper:v2-uvx: the registry lookup failed'
says "ghcr.io/example/tool:3.1 is still $(sha 3)"

# answers without a digest
for text in '' 'null' '{}' '{"digest":null}' '{"digest":""}' '{"digest":"latest"}' 'not json' \
  "$(manifest "$(sha 1)0")" "$(manifest "x $(sha 1)")" "$(manifest "$(sha 1)")$(manifest "$(sha 1)")"; do
  row 1 "$lookups" "answer '${server%@*}' '$text'" pins charts
  says '::error::example/server:1.0.0: the registry lookup failed'
  silent 'is now'
done

# ── the list ──
for command in scan pins; do
  row 1 '' 'chart demo application' "$command" charts
  says 'lists no image'
  says 'the images cannot be listed'
  row 1 '' 'rm -r charts' "$command" charts
  says 'the images cannot be listed'
done
# a copy beside a stub lister: one that lists nothing, and one that fails after it printed a line
mkdir "$tmp/alone"
cp "$checker" "$tmp/alone/check-chart-images.sh"
run_checker="$tmp/alone/check-chart-images.sh"
for command in scan pins; do
  printf '#!/usr/bin/env bash\n' >"$tmp/alone/list-chart-images.sh"
  chmod +x "$tmp/alone/list-chart-images.sh"
  row 1 '' ':' "$command"
  says 'no image to check'
  printf '#!/usr/bin/env bash\necho "demo server %s"\nexit 1\n' "$server" >"$tmp/alone/list-chart-images.sh"
  row 1 '' ':' "$command"
  says 'the images cannot be listed'
done
run_checker=''

# ── arguments and tools ──
row 1 '' ':'
says 'usage:'
row 1 '' ':' both charts
says 'usage:'
row 1 '' ':' scan charts extra
says 'usage:'
mkdir "$tmp/empty" "$tmp/no-jq"
cp "$tmp/bin/docker" "$tmp/no-jq/docker"
run_path="$tmp/empty"
row 1 '' ':' scan charts
says 'trivy not found'
row 1 '' ':' pins charts
says 'docker not found'
run_path="$tmp/no-jq"
row 1 '' ':' pins charts
says 'jq not found'

if ((failures)); then
  echo "test-check-chart-images: ${failures} failed"
  exit 1
fi
echo "test-check-chart-images: all passed"
