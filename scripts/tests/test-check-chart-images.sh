#!/usr/bin/env bash
# Tests for scripts/check-chart-images.sh, on fake charts with a stub trivy and docker (needs ruby and jq).
# CHECKER=/path runs them against another copy, which needs list-chart-images.sh beside it.
# shellcheck disable=SC2016 # the stub bodies are literal, and each row's change is eval'd inside its fixture
set -euo pipefail

checker="${CHECKER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-chart-images.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/check-chart-images.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# sha N: a digest
sha() { printf 'sha256:%064d' "$1"; }

server="example/server:1.0.0@$(sha 1)"
tool="ghcr.io/example/tool:3.1@$(sha 3)"
helper="registry.example.com:5000/a/b/helper:v2-uvx@$(sha 2)"

# Both stubs log their call. trivy fails on an image the file bad lists. docker prints registry/<tag> for
# the tag, with / and : as _, then exits with registry/<tag>.status if there is one.
mkdir "$tmp/bin"
cat >"$tmp/bin/trivy" <<'STUB'
#!/usr/bin/env bash
printf 'trivy %s\n' "$*" >>calls
! grep -qxF -- "${!#}" bad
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

# row STATUS WANT_CALLS CHANGE [ARG...]: apply CHANGE to a tree whose images all pass, run with ARG, then
# expect STATUS and exactly WANT_CALLS. says and silent then check the output of that run.
row() {
  local status="$1" calls="$2" change="$3" got=0 made ref
  shift 3
  run="${change} $*"
  cd "$tmp"
  rm -rf work
  mkdir -p work/registry
  cd work
  : >calls
  : >bad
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
flags='image --image-src remote --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1'
# each image once, though two charts list the helper; by digest, the tag dropped and the port kept
server_at="example/server@$(sha 1)"
tool_at="ghcr.io/example/tool@$(sha 3)"
helper_at="registry.example.com:5000/a/b/helper@$(sha 2)"
scans="trivy $flags $server_at${nl}trivy $flags $tool_at${nl}trivy $flags $helper_at"
inspect() { printf "docker buildx imagetools inspect %s --format {{json .Manifest}}" "${1%@*}"; }
lookups="$(inspect "$server")${nl}$(inspect "$tool")${nl}$(inspect "$helper")"

# ── scan ──
row 0 "$scans" ':' scan charts
silent '::error::'
row 0 "$scans" ':' scan # ./charts
row 1 "$scans" 'printf "%s\n" "$server_at" "$helper_at" >bad' scan charts
says "::error::$server failed the scan"
says "::error::$helper failed the scan"
silent "::error::$tool"
for image in "$server_at" "$tool_at" "$helper_at"; do
  row 1 "$scans" "echo '$image' >bad" scan charts
  says '::error::'
done

# ── pins ──
row 0 "$lookups" ':' pins charts
says "example/server:1.0.0 is still $(sha 1)"
silent '::error::'
row 0 "$lookups" ':' pins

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
