#!/usr/bin/env bash
# Tests for scripts/package-unpublished-charts.sh, with helm and a stub gh.
# PACKAGER=/path runs them against another copy, with list-unpublished-charts.sh and
# compare-chart-archives.sh next to it.
# shellcheck disable=SC2016 # stub bodies are literal, and each case's change is eval'd inside its fixture
# shellcheck disable=SC2034 # some variables are read only by eval'd conditions
set -euo pipefail

packager="${PACKAGER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/package-unpublished-charts.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/package-unpublished-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# The provenance suite runs real Helm verification; this suite isolates release and registry checks.
mkdir "$tmp/scripts"
cp "$packager" "$tmp/scripts/"
for file in list-unpublished-charts.sh compare-chart-archives.sh; do
  if [[ -f ${packager%/*}/$file ]]; then
    cp "${packager%/*}/$file" "$tmp/scripts/"
  fi
done
cp "${packager%/*}/chart-provenance.sh" "$tmp/scripts/provenance-functions.sh"
cat >"$tmp/scripts/chart-provenance.sh" <<'STUB'
#!/usr/bin/env bash
if [[ ${BASH_SOURCE[0]} != "$0" ]]; then
  source "${BASH_SOURCE[0]%/*}/provenance-functions.sh"
else
  [[ $1 == verify && -f $2.prov ]]
fi
STUB
chmod +x "$tmp/scripts/chart-provenance.sh"

export STATE="$tmp/state"

# The gh stub logs each call to $STATE/calls. $STATE/releases holds one folder of assets per release.
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'gh %s\n' "$*" >>"$STATE/calls"
case "$1" in
  api) # repos/R/releases/tags/TAG --jq FILTER: tab-separated digest and name per asset
    if [[ -n ${FAIL_VIEW:-} ]]; then
      printf '%s\n' "$FAIL_VIEW" >&2
      exit 1
    fi
    tag="${2#repos/Octo/charts-repo/releases/tags/}"
    if [[ ! -d $STATE/releases/${tag//%2B/+} ]]; then
      echo '{"message":"Not Found","status":"404"}' # gh prints the body too
      echo 'gh: Not Found (HTTP 404)' >&2
      exit 1
    fi
    cd "$STATE/releases/${tag//%2B/+}"
    for asset in *; do
      [[ ! -f $asset ]] || printf 'sha256:%s\t%s\n' "$(shasum -a 256 "$asset" | cut -d ' ' -f 1)" "$asset"
    done
    ;;
  release) # download TAG --repo R --pattern FILE --dir DIR
    if [[ $5 != Octo/charts-repo ]]; then
      echo 'HTTP 403: Resource not accessible' >&2
      exit 1
    fi
    if [[ -n ${FAIL_DOWNLOAD:-} ]]; then
      echo 'HTTP 502: Bad Gateway' >&2
      exit 1
    fi
    [[ -n ${NO_FILE:-} ]] || cp "$STATE/${DRAFT:-releases}/$3/$7" "$9/$7"
    ;;
esac
STUB
chmod +x "$tmp/bin/gh"

# mangle.rb ARCHIVE CHANGE: rewrite an archive with other mtimes and gzip wrapper, changed as named
cat >"$tmp/mangle.rb" <<'RUBY'
require 'zlib'
require 'stringio'
path, change = ARGV
tar = Zlib::GzipReader.open(path, &:read).b
entries = []
offset = 0
until (header = tar.byteslice(offset, 512)).count("\0") == 512
  size = header[124, 12].to_i(8)
  entries << [header, tar.byteslice(offset + 512, size)]
  offset += 512 + (size + 511) / 512 * 512
end

def field(header, at, length, value)
  header[at, length] = value.b.ljust(length, "\0")
end

# rewrite the checksum of the header that the bytes start with
def seal(bytes)
  bytes[148, 8] = ' ' * 8
  bytes[148, 8] = format("%06o\0 ", bytes.byteslice(0, 512).bytes.sum)
end

def block(header, data)
  header = header.dup
  field(header, 124, 12, format('%011o', data.bytesize))
  field(header, 136, 12, format('%011o', 1_000_000_000))
  seal(header)
  header + data + "\0".b * (-data.bytesize % 512)
end

def gz(bytes, comment = nil)
  io = StringIO.new(''.b)
  writer = Zlib::GzipWriter.new(io)
  writer.comment = comment if comment
  writer.write(bytes)
  writer.close
  io.string
end

target = entries.find { |entry| entry[0][0, 100].delete("\0").end_with?('/templates/cm.yaml') }
header, data = target
extra = [header.dup, "extra\n".b]
field(extra[0], 0, 100, 'demo/templates/extra.yaml')
case change
when 'retimed' then nil
when 'reversed' then entries.reverse!
when 'content' then target[1] = data.sub('ConfigMap', 'SecretMap')
when 'longer' then target[1] = data + "# more\n"
when 'extra' then entries << extra
when 'missing' then entries.delete(target)
when 'duplicate' then entries << target
when 'replaced by a duplicate' then entries[entries.index(target)] = entries.find { |entry| entry != target }
when 'renamed' then field(header, 0, 100, 'demo/templates/cn.yaml')
when 'split name' # the same full name to a reader that always joins the prefix field, not to helm
  field(header, 0, 100, 'cm.yaml')
  field(header, 257, 8, '')
  field(header, 345, 155, 'demo/templates')
when 'link' then field(header, 157, 100, 'values.yaml')
when 'type' then header[156] = '2'
when 'mode' then field(header, 100, 8, '0000755')
when 'dangling PAX header' # one with no entry after it
  pax = [header.dup, "9 path=x\n".b]
  field(pax[0], 0, 100, 'PaxHeaders.0/extra')
  pax[0][156] = 'x'
  entries << pax
when 'swapped PAX headers'
  first, second = entries.each_index.select { |i| entries[i][0][156] == 'x' }
  abort 'helm wrote no two PAX headers' unless second
  entries[first], entries[second] = entries[second], entries[first]
end
blocks = entries.map { |entry| block(*entry) }.join
ending = "\0".b * 1024
out =
  case change
  when 'second gzip member' then gz(blocks) + gz(block(*extra) + ending)
  when 'bytes after the gzip' then gz(blocks + ending) + 'junk'
  when 'second member at a read boundary'
    # padded so that the gzip reader reads no further than the stream, and only the file shows the rest
    padding = -(gz(blocks + ending).bytesize + 1) % 65_536
    gz(blocks + ending, 'x' * padding) + gz(block(*extra) + ending)
  when 'entry after the end' then gz(blocks + ending + block(*extra))
  when 'no end' then gz(blocks)
  when 'cut' then gz(blocks.byteslice(0, blocks.bytesize - 700))
  when 'size' # base-256, which tar readers take and this one refuses
    field(blocks, 124, 12, "\x80".b)
    seal(blocks)
    gz(blocks + ending)
  when 'bad checksum'
    blocks[148, 6] = format('%06o', blocks[148, 6].to_i(8) + 1)
    gz(blocks + ending)
  when 'garbage checksum'
    field(blocks, 148, 8, 'checksum')
    gz(blocks + ending)
  when 'garbage mtime'
    field(blocks, 136, 12, 'yesterday')
    seal(blocks)
    gz(blocks + ending)
  when 'not gzip' then 'not an archive'
  else gz(blocks + ending)
  end
File.binwrite(path, out)
RUBY

# chart NAME VERSION: write charts/NAME
chart() {
  mkdir -p "charts/$1/templates"
  printf '%s\n' 'apiVersion: v2' "name: $1" "version: $2" >"charts/$1/Chart.yaml"
  echo 'key: value' >"charts/$1/values.yaml"
  printf '%s\n' 'apiVersion: v1' 'kind: ConfigMap' 'metadata: {name: x}' >"charts/$1/templates/cm.yaml"
}
index() { printf '%s\n' "$@" >index.yaml; }
# release CHART_VERSION [CHANGE]: a GitHub release holding the chart's archive, changed
release() {
  local dir="$STATE/releases/$1"
  mkdir -p "$dir"
  helm package "charts/${1%-*}" --destination "$dir" >/dev/null
  ruby "$tmp/mangle.rb" "$dir/$1.tgz" "${2:-retimed}"
  printf 'paired provenance\n' >"$dir/$1.tgz.prov"
}
# fixture: chart demo 1.2.3, not yet in the index, no release
fixture() {
  cd "$tmp"
  rm -rf work "$STATE"
  mkdir -p work "$STATE/releases"
  cd work
  chart demo 1.2.3
  index 'entries:' '  demo: [{version: 1.0.0}]'
  unset FAIL_VIEW FAIL_DOWNLOAD NO_FILE DRAFT
}

# run [ARG...]: run the packager, keeping its status, stdout, stderr and calls
run() {
  (($#)) || set -- index.yaml out
  : >"$STATE/calls"
  status=0
  output="$(GITHUB_REPOSITORY="${repository-Octo/charts-repo}" PATH="${run_path-$tmp/bin:$PATH}" \
    "$BASH" "$tmp/scripts/${packager##*/}" "$@" 2>"$tmp/err")" || status=$?
  err="$(<"$tmp/err")"
  calls="$(<"$STATE/calls")"
}
check() { # LABEL CONDITION
  if ! eval "$2"; then
    echo "FAIL $1: $2"
    printf '  status %s\n  stdout: %s\n  stderr: %s\n  calls: %s\n' "$status" "$output" "$err" "$calls"
    failures=$((failures + 1))
  fi
}
archives() { # DIR: the names of the archives in it
  find "$1" -name '*.tgz' 2>/dev/null | sed 's|.*/||' | sort | paste -s -d , -
}
released() { echo "$STATE/releases/$1/$1.tgz"; }
view() { echo "gh api repos/Octo/charts-repo/releases/tags/$1 --jq .assets[] | [.digest, .name] | @tsv"; }
# refuses LABEL MESSAGE: fails with MESSAGE, prints nothing and leaves no archive
refuses() {
  check "$1" '[[ $status != 0 && -z $output ]]'
  check "$1" "[[ \$err == *'$2'* ]]"
  check "$1" '[[ -z $(archives out) ]]'
}

# no release: the fresh archive
fixture
run
check 'no release' '[[ $status == 0 && $output == demo=1.2.3 && $(archives out) == demo-1.2.3.tgz ]]'
check 'no release: one call' '[[ $calls == "$(view demo-1.2.3)" ]]'
check 'no release: the chart' '[[ $(helm show chart out/demo-1.2.3.tgz) == *"version: 1.2.3"* ]]'
check 'the script is executable, as the workflow runs it' '[[ -x $packager ]]'

# a release with the same chart: its own bytes, though a fresh archive differs
for change in retimed reversed; do
  fixture
  release demo-1.2.3 "$change"
  run
  check "$change" '[[ $status == 0 && $output == demo=1.2.3 ]]'
  check "$change: released bytes" 'cmp -s "$(released demo-1.2.3)" out/demo-1.2.3.tgz'
  check "$change: released provenance" 'cmp -s "$(released demo-1.2.3).prov" out/demo-1.2.3.tgz.prov'
done
check 'download' '[[ $calls == "$(view demo-1.2.3)"$'\''\n'\''"gh release download demo-1.2.3 --repo Octo/charts-repo --pattern demo-1.2.3.tgz --dir "* ]]'

# a + in a version is a space in a URL unless it is encoded
fixture
chart demo 1.2.3+build.1
release demo-1.2.3+build.1
run
check 'build metadata' '[[ $status == 0 && $output == demo=1.2.3+build.1 && $calls == "$(view demo-1.2.3%2Bbuild.1)"* ]]'
check 'build metadata: released bytes' 'cmp -s "$(released demo-1.2.3+build.1)" out/demo-1.2.3+build.1.tgz'

# a dependency is fetched into the archive, or packaging fails
for have in yes no; do
  fixture
  chart lib 0.1.0
  mkdir libs
  mv charts/lib libs/lib
  [[ $have == yes ]] || rm -r libs/lib
  printf '%s\n' 'dependencies:' '  - {name: lib, version: 0.1.0, repository: "file://../../libs/lib"}' >>charts/demo/Chart.yaml
  run
  if [[ $have == yes ]]; then
    check 'dependency' '[[ $status == 0 && $(tar -tzf out/demo-1.2.3.tgz) == *demo/charts/lib/Chart.yaml* ]]'
  else
    refuses 'missing dependency' 'helm package of charts/demo failed'
  fi
done

# a release with anything else
differs() { # CHANGE REASON
  fixture
  release demo-1.2.3 "$1"
  run
  refuses "$1" 'holds another chart than charts/demo: bump the version'
  check "$1: reason" "[[ \$err == *'$2'* ]]"
}
for change in content longer extra missing duplicate 'replaced by a duplicate' renamed 'split name' link type mode \
  'dangling PAX header'; do
  differs "$change" 'the archives differ'
done
differs 'second gzip member' 'data after the gzip stream'
differs 'bytes after the gzip' 'data after the gzip stream'
differs 'entry after the end' 'data after the end of the tar'
differs 'no end' 'truncated tar'
differs 'cut' 'truncated tar'
differs 'second member at a read boundary' 'data after the gzip stream'
differs 'size' 'unreadable entry size'
differs 'bad checksum' 'bad header checksum'
differs 'garbage checksum' 'bad header checksum'
differs 'garbage mtime' 'unreadable modification time'
differs 'not gzip' 'cannot read an archive'

# the comparison on its own: without both archives it must not pass
compare="$(dirname "$packager")/compare-chart-archives.sh"
fixture
release demo-1.2.3
cp "$(released demo-1.2.3)" copy.tgz
for args in '' 'copy.tgz' 'copy.tgz copy.tgz copy.tgz' 'copy.tgz copy.tgz' 'copy.tgz none.tgz'; do
  status=0
  # shellcheck disable=SC2086 # split into arguments
  output="$("$compare" $args 2>&1)" || status=$?
  case "$args" in
    'copy.tgz copy.tgz') check 'compare: equal' '[[ $status == 0 && -z $output ]]' ;;
    'copy.tgz none.tgz') check 'compare: no such file' '[[ $status != 0 && $output == "cannot read an archive: "* ]]' ;;
    *) check "compare: arguments '$args'" '[[ $status == 2 && $output == usage:* ]]' ;;
  esac
done

# names too long for a tar header go into PAX headers, which have to stay with their entries
long="$(printf 'n%.0s' {1..120})"
long_names() {
  fixture
  mkdir charts/demo/files
  echo one >"charts/demo/files/a$long"
  echo two >"charts/demo/files/b$long"
}
long_names
release demo-1.2.3
run
check 'long names' '[[ $status == 0 && $output == demo=1.2.3 ]]'
long_names
release demo-1.2.3 'swapped PAX headers'
run
refuses 'swapped PAX headers' 'the archives differ'

# the chart moved on under an unchanged version
fixture
release demo-1.2.3
echo 'key: other' >charts/demo/values.yaml
run
refuses 'chart changed since its release' 'bump the version'

# a release without the archive
for asset in none demo-1.2.3.tgz.prov other-1.2.3.tgz; do
  fixture
  mkdir "$STATE/releases/demo-1.2.3"
  [[ $asset == none ]] || touch "$STATE/releases/demo-1.2.3/$asset"
  run
  refuses "release with asset $asset" 'has no demo-1.2.3.tgz: bump the version, or the maintainer deletes the release and its tag'
done

# only gh's exact 404 line means there is no release
for error in \
  'gh: Bad credentials (HTTP 401)' \
  'gh: Internal Server Error (HTTP 500)' \
  'error connecting to api.github.com' \
  'Get "https://api.github.com/repos/o/r/releases/tags/demo-1.2.3": dial tcp: i/o timeout' \
  'gh: Not Found (HTTP 404), or access denied' \
  'error: gh: Not Found (HTTP 404)' \
  'gh: Not Found' \
  'release not found' \
  ' '; do
  fixture
  export FAIL_VIEW="$error"
  run
  refuses "gh error '$error'" 'cannot tell whether the GitHub release demo-1.2.3 exists'
done

fixture
release demo-1.2.3
export FAIL_DOWNLOAD=1
run
refuses 'download fails' 'cannot download demo-1.2.3.tgz'
unset FAIL_DOWNLOAD
export NO_FILE=1
run
refuses 'download gives nothing' 'gave no demo-1.2.3.tgz'

fixture
release demo-1.2.3
mkdir "$STATE/drafts"
cp -R "$STATE/releases/demo-1.2.3" "$STATE/drafts/"
proof="$STATE/releases/demo-1.2.3/demo-1.2.3.tgz.prov"
mv "$proof" "$proof extra"
export DRAFT=drafts
run
refuses 'release proof has a different asset name' 'has no demo-1.2.3.tgz.prov'

# gh downloads the file of a leftover draft: the same chart, but not the published bytes
fixture
release demo-1.2.3
mkdir "$STATE/drafts"
cp -R "$STATE/releases/demo-1.2.3" "$STATE/drafts/"
ruby "$tmp/mangle.rb" "$STATE/drafts/demo-1.2.3/demo-1.2.3.tgz" reversed
export DRAFT=drafts
run
refuses 'leftover draft' 'is not the published one'

# two charts: both or neither
two() {
  fixture
  chart other 0.2.0
}
two
release other-0.2.0
run
check 'two charts' '[[ $status == 0 && $output == demo=1.2.3$'\''\n'\''other=0.2.0 ]]'
check 'two charts: archives' '[[ $(archives out) == demo-1.2.3.tgz,other-0.2.0.tgz ]]'
check 'two charts: released bytes' 'cmp -s "$(released other-0.2.0)" out/other-0.2.0.tgz'
two
release other-0.2.0 content
run
refuses 'the second chart fails' 'holds another chart than charts/other'

# published versions are left alone
two
index 'entries:' '  demo: [{version: 1.2.3}]'
run
check 'one published' '[[ $status == 0 && $output == other=0.2.0 && $(archives out) == other-0.2.0.tgz ]]'
index 'entries:' '  demo: [{version: 1.2.3}]' '  other: [{version: 0.2.0}]'
rm -r out
run
check 'nothing unpublished' '[[ $status == 0 && -z $output && -z $calls && -z $(archives out) ]]'

fixture
index 'entries:' '  demo: [{version: 1.3.0}]'
run
refuses 'lower version' 'demo 1.2.3 is lower than "1.3.0"'
check 'lower version: no calls' '[[ -z $calls ]]'

fixture
rm index.yaml
run
refuses 'no index' 'cannot list the unpublished charts'

# the output folder
fixture
run index.yaml deep/er/out
check 'missing folder' '[[ $status == 0 && $(archives deep/er/out) == demo-1.2.3.tgz ]]'
fixture
mkdir out
touch out/notes.txt
run
check 'other files' '[[ $status == 0 && $(archives out) == demo-1.2.3.tgz ]]'
for stale in stale-1.0.0.tgz .hidden.tgz; do
  fixture
  mkdir out
  echo stale >"out/$stale"
  run
  check "$stale" '[[ $status != 0 && -z $output && -z $calls ]]'
  check "$stale" '[[ $err == *"out already holds an archive"* ]]'
  check "$stale: untouched" "[[ \$(archives out) == $stale && \$(<out/$stale) == stale ]]"
done

# another charts folder
fixture
mv charts elsewhere
run index.yaml out elsewhere
check 'charts folder' '[[ $status == 0 && $output == demo=1.2.3 && $(archives out) == demo-1.2.3.tgz ]]'

fixture
mv charts/demo charts/renamed
run
refuses 'folder not named after the chart' 'helm package of charts/demo failed'

fixture
echo 'key: [' >charts/demo/values.yaml
run
refuses 'helm package fails' 'helm package of charts/demo failed'

# A chart built on a library chart in the same tree, its lock committed and nothing built, as in a
# fresh checkout.
library_template() { # CONFIGMAP NAME
  printf '%s\n' '{{- define "common.cm" -}}' 'apiVersion: v1' 'kind: ConfigMap' "metadata: {name: $1}" \
    '{{- end }}' >charts/common/templates/_cm.tpl
}
library_version() { # VERSION
  printf '%s\n' 'apiVersion: v2' 'name: common' 'type: library' "version: $1" >charts/common/Chart.yaml
}
library_fixture() {
  fixture
  mkdir -p charts/common/templates
  library_version 0.1.0
  library_template x
  echo '{{ include "common.cm" . }}' >charts/demo/templates/cm.yaml
  printf '%s\n' 'dependencies:' '  - {name: common, version: 0.1.0, repository: "file://../common"}' \
    >>charts/demo/Chart.yaml
  helm dependency update --skip-refresh charts/demo >/dev/null
  rm -r charts/demo/charts
}
build_library() { helm dependency build --skip-refresh charts/demo >/dev/null; }

# packaged twice: the same chart both times, and the lock is left as it is
library_fixture
cp charts/demo/Chart.lock committed.lock
run index.yaml first
check 'library: first package' '[[ $status == 0 && $output == common=0.1.0$'\''\n'\''demo=1.2.3 ]]'
check 'library: in the archive' '[[ $(tar -tzf first/demo-1.2.3.tgz) == *demo/charts/common/templates/_cm.tpl* ]]'
run index.yaml second
check 'library: second package' '[[ $status == 0 ]]'
check 'library: equal archives' '"$compare" first/demo-1.2.3.tgz second/demo-1.2.3.tgz'
check 'library: lock unchanged' 'cmp -s committed.lock charts/demo/Chart.lock'

# the library edited at the same version: the copy built before the edit must not hide it
library_fixture
index 'entries:' '  common: [{version: 0.1.0}]' '  demo: [{version: 1.0.0}]'
build_library
release demo-1.2.3
run
check 'library: released' '[[ $status == 0 && $output == demo=1.2.3 ]]'
check 'library: released bytes' 'cmp -s "$(released demo-1.2.3)" out/demo-1.2.3.tgz'
rm -r out
library_template y
run
refuses 'library edited at the same version' 'holds another chart than charts/demo: bump the version'
check 'library edited at the same version: reason' "[[ \$err == *'the archives differ'* ]]"

# the library raised and the consumer's pin not: the library packages, and still nothing is written
library_fixture
build_library
library_version 0.2.0
run
refuses 'stale library pin' 'helm package of charts/demo failed'
check 'stale library pin: reason' '[[ $err == *"get a valid version"* ]]'
check 'stale library pin: no file' '[[ -z $(find out -type f) ]]'

# bad input: nothing is called
rejects() { # LABEL CHANGE MESSAGE [ARG...]
  local label="$1" change="$2" message="$3"
  shift 3
  fixture
  eval "$change"
  run "$@"
  unset repository run_path
  refuses "$label" "$message"
  check "$label: no calls" '[[ -z $calls ]]'
}
rejects 'one argument' ':' 'usage:' index.yaml
rejects 'four arguments' ':' 'usage:' index.yaml out charts extra
rejects 'empty output folder' ':' 'usage:' index.yaml ''
rejects 'output is a file' 'touch out' 'cannot create out'
rejects 'no repository' 'repository=' 'GITHUB_REPOSITORY is not set'
mkdir "$tmp/no-tools"
rejects 'no tools' 'run_path="$tmp/no-tools"' 'helm not found'

if ((failures)); then
  echo "test-package-unpublished-charts: ${failures} failed"
  exit 1
fi
echo "test-package-unpublished-charts: all passed"
