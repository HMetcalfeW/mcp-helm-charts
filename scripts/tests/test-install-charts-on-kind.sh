#!/usr/bin/env bash
# Tests for scripts/install-charts-on-kind.sh, with stub helm and kubectl and no cluster.
# INSTALLER=/path runs them against another copy.
# shellcheck disable=SC2016 # each row's change is eval'd inside its fixture
set -euo pipefail

installer="${INSTALLER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/install-charts-on-kind.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/install-charts-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0
url=https://charts.example.com/repo
flags='--namespace ns --kube-context kind-chart-testing --timeout 180s'

# the fixture is its own repository, whatever the caller's git settings are
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

export CALLS="$tmp/calls"
# the installer's temporary folders go here, so that one left behind shows
export TMPDIR="$tmp/scratch"
mkdir "$tmp/bin"
# Logs each call, with a values file replaced by its content. A call that starts with
# $FAIL_ON fails.
cat >"$tmp/bin/helm" <<'SH'
#!/usr/bin/env bash
line=helm previous=''
for arg in "$@"; do
  if [[ $previous == -f ]]; then line="$line $(cat "$arg")"; else line="$line $arg"; fi
  previous="$arg"
done
echo "$line${HELM_KUBEAPISERVER:+ with HELM_KUBEAPISERVER}" >>"$CALLS"
if [[ -n ${FAIL_ON:-} && $line == "helm ${FAIL_ON}"* ]]; then exit 1; fi
case "$1 $2" in
  'show chart') if [[ -d $3 ]]; then cat "$3/Chart.yaml"; else cat "$3"; fi ;; # an archive is its Chart.yaml
  'search repo') echo "$SEARCH" ;;
esac
SH
# Reading the current context touches no cluster, so it is not logged. An empty $CONTEXT is none set.
cat >"$tmp/bin/kubectl" <<'SH'
#!/usr/bin/env bash
if [[ "$*" == 'config current-context' ]]; then
  [[ -n $CONTEXT ]] || { echo 'error: current-context is not set' >&2; exit 1; }
  echo "$CONTEXT"
  exit 0
fi
echo "kubectl $*" >>"$CALLS"
if [[ -n ${KUBECTL_FAILS:-} && "$*" != *'-o name' ]]; then exit 1; fi
if [[ "$*" == *'-o name' ]]; then echo pod/server; fi
SH
chmod +x "$tmp/bin/helm" "$tmp/bin/kubectl"

chart() { # chart NAME VALUES...: each values file holds <chart>-<file>
  local name="$1" file
  shift
  mkdir -p "charts/$name/ci"
  printf 'apiVersion: v2\nname: %s\nversion: 0.2.0\n' "$name" >"charts/$name/Chart.yaml"
  for file in "$@"; do echo "${name}-${file}" >"charts/$name/ci/${file}-values.yaml"; done
}

library() { # library NAME: a library chart, with no ci/ values
  mkdir -p "charts/$1"
  printf 'apiVersion: v2\nname: %s\ntype: library\nversion: 0.2.0\n' "$1" >"charts/$1/Chart.yaml"
}

archive() { # archive NAME VERSION LINE...: dist/NAME-VERSION.tgz, holding what helm show chart prints
  local name="$1" version="$2"
  shift 2
  mkdir -p dist
  printf '%s\n' 'apiVersion: v2' "name: $name" "version: $version" "$@" >"dist/${name}-${version}.tgz"
}

# a repository with one chart, tagged as published 0.1.0, whose tree has moved on
fixture() {
  cd "$tmp"
  rm -rf work "$TMPDIR"
  mkdir work "$TMPDIR"
  cd work
  chart demo install
  echo demo-at-tag >charts/demo/ci/install-values.yaml
  git init -q
  git add .
  git commit -q -m published
  git tag demo-0.1.0
  echo demo-in-tree >charts/demo/ci/install-values.yaml
  : >"$CALLS"
  export FAIL_ON='' KUBECTL_FAILS='' CONTEXT=kind-chart-testing
  unset HELM_KUBEAPISERVER
  export SEARCH='[{"name":"published/demo","version":"0.1.0"}]'
}

# run STATUS WANT ARGS...: expect the exit status, and WANT in the output
run() {
  local status="$1" want="$2" out got=0
  shift 2
  out="$(PATH="$tmp/bin:$PATH" "$BASH" "$installer" "$@" 2>&1)" || got=$?
  if [[ $got != "$status" || $out != *"$want"* ]]; then
    echo "FAIL ${label}: want ${status} '${want}', got ${got}: ${out}"
    failures=$((failures + 1))
  fi
}

# calls LINE...: expect exactly these helm and kubectl calls, in this order
calls() {
  local want=''
  (($# == 0)) || want="$(printf '%s\n' "$@")"
  if [[ "$(cat "$CALLS")" != "$want" ]]; then
    printf 'FAIL %s: want calls\n%s\ngot\n%s\n' "$label" "$want" "$(cat "$CALLS")"
    failures=$((failures + 1))
  fi
}

no_leftovers() { # no temporary folder of the installer is left
  local left
  left="$(find "$TMPDIR" -maxdepth 1 -name 'install-charts.*')"
  if [[ -n $left ]]; then
    echo "FAIL ${label}: left behind ${left}"
    failures=$((failures + 1))
  fi
}

diagnostics=(
  'kubectl --context kind-chart-testing get pods --namespace ns -o wide'
  'kubectl --context kind-chart-testing get events --namespace ns --sort-by=.lastTimestamp'
  'kubectl --context kind-chart-testing describe pods --namespace ns'
  'kubectl --context kind-chart-testing get pods --namespace ns -o name'
  'kubectl --context kind-chart-testing logs --namespace ns pod/server --all-containers --prefix --tail=200'
  'kubectl --context kind-chart-testing logs --namespace ns pod/server --all-containers --prefix --tail=200 --previous'
)

build='helm dependency build --skip-refresh charts/demo'
build_other='helm dependency build --skip-refresh charts/other'

# ── Kube context ─────────────────────────────────────────────────────────────
for context in prod docker-desktop my-kind-cluster kind KIND-ci ''; do
  for mode in install upgrade archives; do
    label="${mode} refused on context '${context}'"
    fixture
    archive demo 0.1.0
    export CONTEXT="$context"
    case $mode in
      install) args=(ns) ;;
      upgrade) args=(--upgrade-from "$url" ns) ;;
      archives) args=(--archives dist ns) ;;
    esac
    run 1 "::error::kube context '${context:-<none>}' is not a kind cluster" "${args[@]}"
    calls
  done
done

label='every cluster call names the context that was checked'
fixture
export CONTEXT=kind-other FAIL_ON='test ci-1'
run 1 'helm test ci-1 failed' ns
other='--namespace ns --kube-context kind-other --timeout 180s'
calls "$build" \
  "helm install ci-1 charts/demo -f demo-in-tree --wait $other" \
  "helm test ci-1 --logs $other" \
  "${diagnostics[@]//kind-chart-testing/kind-other}"

label='HELM_KUBEAPISERVER cannot redirect helm'
fixture
export HELM_KUBEAPISERVER=https://cluster.example.com
run 0 '1 releases passed' ns
calls "$build" \
  "helm install ci-1 charts/demo -f demo-in-tree --wait $flags" \
  "helm test ci-1 --logs $flags" \
  "helm uninstall ci-1 --wait $flags"

# ── Install ──────────────────────────────────────────────────────────────────
label='every values file of every chart, one release at a time'
fixture
rm -r charts/demo
chart demo a b
chart other c
echo ignored >charts/demo/ci/notes.yaml
run 0 '3 releases passed' ns
calls "$build" \
  "helm install ci-1 charts/demo -f demo-a --wait $flags" \
  "helm test ci-1 --logs $flags" \
  "helm uninstall ci-1 --wait $flags" \
  "helm install ci-2 charts/demo -f demo-b --wait $flags" \
  "helm test ci-2 --logs $flags" \
  "helm uninstall ci-2 --wait $flags" \
  "$build_other" \
  "helm install ci-3 charts/other -f other-c --wait $flags" \
  "helm test ci-3 --logs $flags" \
  "helm uninstall ci-3 --wait $flags"

# a failed step stops the run, after diagnostics
install="helm install ci-1 charts/demo -f demo-a --wait $flags"
helm_test="helm test ci-1 --logs $flags"
uninstall="helm uninstall ci-1 --wait $flags"
for step in install test uninstall; do
  label="failed $step"
  fixture
  chart demo a b
  rm charts/demo/ci/install-values.yaml
  export FAIL_ON="$step ci-1"
  run 1 "helm $step ci-1 failed in namespace ns" ns
  case $step in
    install) calls "$build" "$install" "${diagnostics[@]}" ;;
    test) calls "$build" "$install" "$helm_test" "${diagnostics[@]}" ;;
    uninstall) calls "$build" "$install" "$helm_test" "$uninstall" "${diagnostics[@]}" ;;
  esac
done

label='failing kubectl does not cut the diagnostics short'
fixture
export FAIL_ON='test ci-1' KUBECTL_FAILS=1
run 1 'helm test ci-1 failed' ns
calls "$build" "helm install ci-1 charts/demo -f demo-in-tree --wait $flags" "$helm_test" "${diagnostics[@]}"

label='chart with no values file'
fixture
chart empty
run 1 'charts/empty has no ci/*-values.yaml' ns

label='chart with no ci directory'
fixture
rm -r charts/demo/ci
run 1 'charts/demo has no ci/*-values.yaml' ns
calls

label='a library chart is skipped, with no ci/ values'
fixture
library common
run 0 '==> charts/common is a library chart: skipped' ns
: >"$CALLS"
run 0 '1 releases passed' ns
calls "$build" \
  "helm install ci-1 charts/demo -f demo-in-tree --wait $flags" \
  "helm test ci-1 --logs $flags" \
  "helm uninstall ci-1 --wait $flags"

for type in '"library"' "'library'" 'library  # shared templates'; do
  label="type: $type is a library too"
  fixture
  library common
  printf 'apiVersion: v2\nname: common\ntype: %s\nversion: 0.2.0\n' "$type" >charts/common/Chart.yaml
  run 0 'charts/common is a library chart' ns
done

# only the chart's own type makes it a library
for lines in 'type: application' $'annotations:\n  type: library' 'type: library-like' 'description: type: library'; do
  label="no ci/ values and '${lines}'"
  fixture
  rm -r charts/demo/ci
  printf '%s\n' "$lines" >>charts/demo/Chart.yaml
  run 1 'charts/demo has no ci/*-values.yaml' ns
  calls
done

label='type: library inside an annotation: the chart is installed'
fixture
printf 'annotations:\n  type: library\n' >>charts/demo/Chart.yaml
run 0 '1 releases passed' ns
calls "$build" \
  "helm install ci-1 charts/demo -f demo-in-tree --wait $flags" \
  "helm test ci-1 --logs $flags" \
  "helm uninstall ci-1 --wait $flags"

label='a failed dependency build stops the run'
fixture
chart other c
export FAIL_ON='dependency build'
run 1 '::error::helm dependency build failed for charts/demo' ns
calls "$build"

label='no charts'
fixture
rm -r charts
run 1 'no charts found' ns
calls

label='bad arguments'
fixture
run 2 'usage:'
run 2 'usage:' ''
run 2 'usage:' ns extra
run 2 'usage:' --wait
run 2 'usage:' --upgrade-from
run 2 'usage:' --upgrade-from "$url"
run 2 'usage:' --upgrade-from '' ns
run 2 'usage:' --archives
run 2 'usage:' --archives dist
run 2 'usage:' --archives '' ns
run 2 'usage:' --archives dist ns extra
run 2 'usage:' --upgrade-from "$url" --archives dist ns
calls

# ── Upgrade ──────────────────────────────────────────────────────────────────
add="helm repo add published $url --force-update"
search='helm search repo published/ -o json'
published="helm install upgrade-1 published/demo --version 0.1.0 -f demo-at-tag --wait $flags"
upgrade="helm upgrade upgrade-1 charts/demo -f demo-at-tag --wait $flags"
tested="helm test upgrade-1 --logs $flags"
removed="helm uninstall upgrade-1 --wait $flags"

label='upgrade from the published version, with the values of its tag'
fixture
run 0 '1 releases passed' --upgrade-from "$url" ns
calls "$add" "$search" "$build" 'helm show chart charts/demo' "$published" "$upgrade" "$tested" "$removed"

label='a library chart is skipped in an upgrade, even when the repository lists it'
fixture
library common
export SEARCH='[{"name":"published/common","version":"0.1.0"},{"name":"published/demo","version":"0.1.0"}]'
run 0 '==> charts/common is a library chart: skipped' --upgrade-from "$url" ns
: >"$CALLS"
run 0 '1 releases passed' --upgrade-from "$url" ns
calls "$add" "$search" "$build" 'helm show chart charts/demo' "$published" "$upgrade" "$tested" "$removed"

label='a failed dependency build stops an upgrade'
fixture
chart other c
export FAIL_ON='dependency build'
run 1 '::error::helm dependency build failed for charts/demo' --upgrade-from "$url" ns
calls "$add" "$search" "$build"

label='a chart that was never published is skipped with a notice'
fixture
chart other c
export SEARCH='[{"name":"published/demo-extra","version":"9.9.9"},{"name":"published/other-thing","version":"1.0.0"}]'
run 0 "::notice::demo is not in $url" --upgrade-from "$url" ns
run 0 "::notice::other is not in $url" --upgrade-from "$url" ns
: >"$CALLS"
run 0 '0 releases passed' --upgrade-from "$url" ns
calls "$add" "$search" "$build" 'helm show chart charts/demo' "$build_other" 'helm show chart charts/other'

label='a second published chart is upgraded too'
fixture
chart other install
git add charts/other
git commit -q -m other
git tag other-0.3.0
export SEARCH='[{"name":"published/demo","version":"0.1.0"},{"name":"published/other","version":"0.3.0"}]'
run 0 '2 releases passed' --upgrade-from "$url" ns
calls "$add" "$search" "$build" 'helm show chart charts/demo' "$published" "$upgrade" "$tested" "$removed" \
  "$build_other" 'helm show chart charts/other' \
  "helm install upgrade-2 published/other --version 0.3.0 -f other-install --wait $flags" \
  "helm upgrade upgrade-2 charts/other -f other-install --wait $flags" \
  "helm test upgrade-2 --logs $flags" \
  "helm uninstall upgrade-2 --wait $flags"

for step in install upgrade test uninstall; do
  label="failed $step during an upgrade"
  fixture
  export FAIL_ON="$step upgrade-1"
  run 1 "helm $step upgrade-1 failed in namespace ns" --upgrade-from "$url" ns
  prefix=("$add" "$search" "$build" 'helm show chart charts/demo' "$published")
  case $step in
    install) calls "${prefix[@]}" "${diagnostics[@]}" ;;
    upgrade) calls "${prefix[@]}" "$upgrade" "${diagnostics[@]}" ;;
    test) calls "${prefix[@]}" "$upgrade" "$tested" "${diagnostics[@]}" ;;
    uninstall) calls "${prefix[@]}" "$upgrade" "$tested" "$removed" "${diagnostics[@]}" ;;
  esac
done

label='unreachable repository'
fixture
export FAIL_ON='repo add'
run 1 "cannot read the chart repository $url" --upgrade-from "$url" ns
calls "$add"

label='repository that cannot be searched'
fixture
export FAIL_ON='search repo'
run 1 "cannot list the charts in $url" --upgrade-from "$url" ns
calls "$add" "$search"

label='published version without a tag'
fixture
git tag -d demo-0.1.0 >/dev/null
run 1 'at tag demo-0.1.0' --upgrade-from "$url" ns
calls "$add" "$search" "$build" 'helm show chart charts/demo'

label='upgrade of a chart with no values file'
fixture
rm charts/demo/ci/install-values.yaml
run 1 'charts/demo has no ci/*-values.yaml' --upgrade-from "$url" ns
calls "$add" "$search"

# ── Archives ─────────────────────────────────────────────────────────────────
show='helm show chart dist/demo-0.1.0.tgz'
install="helm install ci-1 dist/demo-0.1.0.tgz -f demo-at-tag --wait $flags"

label='an archive is installed with the values of its release tag, and nothing is built'
fixture
archive demo 0.1.0
run 0 '1 releases passed' --archives dist ns
calls "$show" "$install" "$helm_test" "$uninstall"
no_leftovers

# helm show chart indents an annotation, so only a line that is all of it names the chart's type
label='type: library inside an annotation: the archive is installed'
fixture
archive demo 0.1.0 'annotations:' '  type: library' 'type: application'
run 0 '1 releases passed' --archives dist ns
calls "$show" "$install" "$helm_test" "$uninstall"

label='the tree is not read'
fixture
archive demo 0.1.0
rm -r charts
run 0 '1 releases passed' --archives dist ns
calls "$show" "$install" "$helm_test" "$uninstall"

# other has a second values file that is a symlink, as the presets of mcp-server are
label='every values file of every archive, and a library is skipped'
fixture
chart other a
mkdir charts/other/presets
echo other-preset >charts/other/presets/x.yaml
ln -s ../presets/x.yaml charts/other/ci/preset-x-values.yaml
git add charts/other
git commit -q -m other
git tag other-0.3.0
echo other-preset-in-tree >charts/other/presets/x.yaml
archive common 0.2.0 'type: library'
archive demo 0.1.0
archive other 0.3.0 'type: application'
run 0 '==> dist/common-0.2.0.tgz is a library chart: skipped' --archives dist ns
: >"$CALLS"
run 0 '3 releases passed' --archives dist ns
calls 'helm show chart dist/common-0.2.0.tgz' \
  "$show" "$install" "$helm_test" "$uninstall" \
  'helm show chart dist/other-0.3.0.tgz' \
  "helm install ci-2 dist/other-0.3.0.tgz -f other-a --wait $flags" \
  "helm test ci-2 --logs $flags" \
  "helm uninstall ci-2 --wait $flags" \
  "helm install ci-3 dist/other-0.3.0.tgz -f other-preset --wait $flags" \
  "helm test ci-3 --logs $flags" \
  "helm uninstall ci-3 --wait $flags"

for step in install test uninstall; do
  label="failed $step of an archive"
  fixture
  archive demo 0.1.0
  export FAIL_ON="$step ci-1"
  run 1 "helm $step ci-1 failed in namespace ns" --archives dist ns
  case $step in
    install) calls "$show" "$install" "${diagnostics[@]}" ;;
    test) calls "$show" "$install" "$helm_test" "${diagnostics[@]}" ;;
    uninstall) calls "$show" "$install" "$helm_test" "$uninstall" "${diagnostics[@]}" ;;
  esac
  no_leftovers
done

label='a folder with no archive'
fixture
mkdir dist
touch dist/notes.txt
run 1 '::error::no chart archive (*.tgz) in dist' --archives dist ns
calls

label='a folder that does not exist'
fixture
run 1 'no chart archive (*.tgz) in nowhere' --archives nowhere ns
calls

label='only a library: nothing was installed'
fixture
archive common 0.2.0 'type: library'
run 1 'no release was installed' --archives dist ns
calls 'helm show chart dist/common-0.2.0.tgz'

label='an archive whose tag is missing'
fixture
archive demo 0.9.0
run 1 'cannot unpack charts/demo at tag demo-0.9.0' --archives dist ns
calls 'helm show chart dist/demo-0.9.0.tgz'

# the tree has values files and the tag has none
label='no values file at the tag'
fixture
git rm -q -r --cached charts/demo/ci
git commit -q -m 'no values'
git tag demo-0.4.0
archive demo 0.4.0
run 1 'no charts/demo/ci/*-values.yaml at tag demo-0.4.0' --archives dist ns
calls 'helm show chart dist/demo-0.4.0.tgz'

label='an archive that cannot be read'
fixture
archive demo 0.1.0
export FAIL_ON='show chart'
run 1 'dist/demo-0.1.0.tgz: cannot read the chart' --archives dist ns
calls "$show"

for lines in '../demo 0.1.0' 'demo 0.1.0/..' 'demo '; do
  label="name and version '${lines}'"
  fixture
  archive demo 0.1.0
  printf 'name: %s\nversion: %s\n' "${lines% *}" "${lines#* }" >dist/demo-0.1.0.tgz
  run 1 "cannot read the chart's name and version" --archives dist ns
  calls "$show"
done

if ((failures)); then
  echo "test-install-charts-on-kind: ${failures} failed"
  exit 1
fi
echo "test-install-charts-on-kind: all passed"
