#!/usr/bin/env bash
# Install every chart with each of its ci/*-values.yaml, run helm test, then uninstall. Library
# charts cannot be installed and are skipped; every other chart gets its dependencies built first.
# With --upgrade-from, install each chart's newest version in that repository instead, upgrade it
# to the tree and run helm test. Both use ci/install-values.yaml as it was at that version's tag:
# an upgrading user brings their old values, and the old schema rejects keys added since.
# With --archives, install each chart archive in DIR instead, with every ci/*-values.yaml that its
# chart had at the tag <name>-<version>. Nothing is taken or built from the tree.
# Run from the repository root. It refuses a kube context that is not a kind cluster (kind-*).
# Usage: scripts/install-charts-on-kind.sh [--upgrade-from REPO_URL | --archives DIR] NAMESPACE
set -euo pipefail

usage() {
  echo "usage: install-charts-on-kind.sh [--upgrade-from REPO_URL | --archives DIR] NAMESPACE" >&2
  exit 2
}

die() {
  echo "::error::$*" >&2
  exit 1
}

repo='' archive_dir=''
if [[ ${1:-} == --upgrade-from ]]; then
  [[ -n ${2:-} ]] || usage
  repo="$2"
  shift 2
elif [[ ${1:-} == --archives ]]; then
  [[ -n ${2:-} ]] || usage
  archive_dir="$2"
  shift 2
fi
[[ $# == 1 && -n $1 && $1 != -* ]] || usage
namespace="$1"
releases=0

# This installs and uninstalls, so it must not reach a real cluster. Every later call names the
# context checked here, so switching the current one mid-run cannot redirect it.
context="$(kubectl config current-context)" || context=''
[[ $context == kind-* ]] ||
  die "kube context '${context:-<none>}' is not a kind cluster, and this script installs and uninstalls releases:" \
    "create one with 'kind create cluster', or run 'kubectl config use-context kind-<name>'"
# helm would take this server over the one in the context
unset HELM_KUBEAPISERVER

kube() {
  kubectl --context "$context" "$@"
}

# Each command may fail without hiding the ones after it. Events show what admission refused.
diagnose() {
  local pod
  echo "==> diagnostics for namespace ${namespace}"
  kube get pods --namespace "$namespace" -o wide || true
  kube get events --namespace "$namespace" --sort-by=.lastTimestamp || true
  kube describe pods --namespace "$namespace" || true
  for pod in $(kube get pods --namespace "$namespace" -o name); do
    kube logs --namespace "$namespace" "$pod" --all-containers --prefix --tail=200 || true
    kube logs --namespace "$namespace" "$pod" --all-containers --prefix --tail=200 --previous || true
  done
}

# run_helm VERB RELEASE ARGS...: run it in the namespace; on failure print diagnostics and stop
run_helm() {
  echo "==> helm $*"
  helm "$@" --namespace "$namespace" --kube-context "$context" --timeout 180s && return 0
  echo "::error::helm $1 $2 failed in namespace ${namespace}" >&2
  diagnose
  exit 1
}

# install_chart CHART [FOLDER]: CHART is what helm installs; FOLDER, if another, holds its ci/ values
install_chart() {
  local chart="$1" folder="${2:-$1}" values release
  for values in "$folder"/ci/*-values.yaml; do
    releases=$((releases + 1))
    release="ci-${releases}"
    echo "==> ${chart} with ${values}"
    run_helm install "$release" "$chart" -f "$values" --wait
    run_helm test "$release" --logs
    run_helm uninstall "$release" --wait
  done
}

upgrade_chart() {
  local chart="$1" name version tag values release
  name="$(helm show chart "$chart" | sed -n 's/^name: //p')"
  [[ -n $name ]] || die "${chart}: cannot read the chart name"
  version="$(jq -r --arg name "published/${name}" '.[] | select(.name == $name) | .version' <<<"$published")"
  if [[ -z $version ]]; then
    echo "::notice::${name} is not in ${repo}: no upgrade to test"
    return 0
  fi

  tag="${name}-${version}"
  values="${workdir}/${name}.yaml"
  git show "refs/tags/${tag}:${chart}/ci/install-values.yaml" >"$values" ||
    die "${name}: cannot read ${chart}/ci/install-values.yaml at tag ${tag} (the checkout needs its tags)"

  releases=$((releases + 1))
  release="upgrade-${releases}"
  echo "==> ${name}: ${version} to the tree"
  run_helm install "$release" "published/${name}" --version "$version" -f "$values" --wait
  run_helm upgrade "$release" "$chart" -f "$values" --wait
  run_helm test "$release" --logs
  run_helm uninstall "$release" --wait
}

install_archives() {
  local archive info name version tag folder values_files
  local archives=("$archive_dir"/*.tgz)
  [[ ${#archives[@]} -gt 0 ]] || die "no chart archive (*.tgz) in ${archive_dir}"
  workdir="$(mktemp -d "${TMPDIR:-/tmp}/install-charts.XXXXXX")"
  trap 'rm -rf "$workdir"' EXIT

  for archive in "${archives[@]}"; do
    info="$(helm show chart "$archive")" || die "${archive}: cannot read the chart"
    name="$(sed -n 's/^name: //p' <<<"$info")"
    version="$(sed -n 's/^version: //p' <<<"$info")"
    # they reach a path and a ref
    [[ $name =~ ^[A-Za-z0-9.+_-]+$ && $version =~ ^[A-Za-z0-9.+_-]+$ ]] ||
      die "${archive}: cannot read the chart's name and version"
    if grep -Fxq 'type: library' <<<"$info"; then
      echo "==> ${archive} is a library chart: skipped"
      continue
    fi
    # the whole folder, not one file at a time: a values file may be a symlink into it
    tag="${name}-${version}"
    mkdir -p "${workdir}/${tag}"
    git archive "refs/tags/${tag}" "charts/${name}" | tar -x -C "${workdir}/${tag}" ||
      die "${name}: cannot unpack charts/${name} at tag ${tag} (the checkout needs its tags)"
    folder="${workdir}/${tag}/charts/${name}"
    values_files=("$folder"/ci/*-values.yaml)
    [[ ${#values_files[@]} -gt 0 ]] || die "${name}: no charts/${name}/ci/*-values.yaml at tag ${tag}"
    install_chart "$archive" "$folder"
  done
  [[ $releases -gt 0 ]] || die "no release was installed: ${archive_dir} holds only library charts"
}

if [[ -n $repo ]]; then
  command -v jq >/dev/null 2>&1 || die "jq not found: run 'brew install jq' or 'apt install jq'"
  helm repo add published "$repo" --force-update || die "cannot read the chart repository ${repo}"
  # the newest stable version of every chart the repository lists
  published="$(helm search repo published/ -o json)" || die "cannot list the charts in ${repo}"
  workdir="$(mktemp -d "${TMPDIR:-/tmp}/install-charts.XXXXXX")"
  trap 'rm -rf "$workdir"' EXIT
fi

shopt -s nullglob
if [[ -n $archive_dir ]]; then
  install_archives
  echo "install-charts-on-kind: ${releases} releases passed"
  exit 0
fi
charts=(charts/*/)
[[ ${#charts[@]} -gt 0 ]] || die "no charts found under charts/"

for chart in "${charts[@]}"; do
  chart="${chart%/}"
  # anchored: only the chart's own type, not a key of the same name further in
  if grep -Eq "^type:[[:space:]]+[\"']?library[\"']?[[:space:]]*(#.*)?\$" "$chart/Chart.yaml"; then
    echo "==> ${chart} is a library chart: skipped"
    continue
  fi
  values_files=("$chart"/ci/*-values.yaml)
  [[ ${#values_files[@]} -gt 0 ]] || die "${chart} has no ci/*-values.yaml, so it cannot be installed"
  # built dependencies are not committed, and a stale copy must not be installed
  helm dependency build --skip-refresh "$chart" || die "helm dependency build failed for ${chart}"
  if [[ -n $repo ]]; then
    upgrade_chart "$chart"
  else
    install_chart "$chart"
  fi
done
echo "install-charts-on-kind: ${releases} releases passed"
