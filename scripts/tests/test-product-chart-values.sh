#!/usr/bin/env bash
# Product chart values with the real helm binary: helm-unittest embeds Helm 3, so only this test shows
# what Helm 4 does with import-values. Runs on a thin fixture chart and on every product chart (an
# application chart other than mcp-server), alone and in a parent chart under an alias. CHARTS=/path
# runs it against another tree.
set -euo pipefail

charts="${CHARTS:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/charts}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/product-chart-values.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0
checked=0
out=''
helm_version="$(helm version --template '{{.Version}}')"

# Copies, so no chart's own charts/ is needed or changed.
cp -R "$charts/mcp-common" "$tmp/mcp-common"

# The fixture: the files every product chart shares, and the least values one can have.
fixture="$tmp/fixture-mcp"
fixture_image="registry.example.com/fixture-mcp:1.0.0@sha256:$(printf '%64s' '' | tr ' ' a)"
mkdir -p "$fixture/files"
cp -R "$charts/mcp-server/templates" "$fixture/templates"
cp "$charts/mcp-server/files/mcp-check.js" "$fixture/files/"
cp "$charts/mcp-server/values.schema.json" "$charts/mcp-server/.helmignore" "$fixture/"
cat >"$fixture/Chart.yaml" <<YAML
apiVersion: v2
name: fixture-mcp
version: 0.1.0
dependencies:
  - name: mcp-common
    version: $(sed -n 's/^version: *//p' "$charts/mcp-common/Chart.yaml")
    repository: file://../mcp-common
    import-values: [defaults]
YAML
cat >"$fixture/values.yaml" <<YAML
mode: native
image:
  repository: ${fixture_image%%:*}
  tag: "${fixture_image#*:}"
YAML

fail() {
  echo "FAIL ${chart##*/}: $1"
  failures=$((failures + 1))
}

# run ARG...: run helm, with everything it prints in $out
run() { out="$(helm "$@" 2>&1)"; }

# succeeds ARG...: run helm; false, after reporting it, when helm fails
succeeds() {
  run "$@" && return
  fail "helm $* failed: $out"
  return 1
}

# rejects TEXT ARG...: the chart does not render with ARG, and the message contains TEXT
rejects() {
  local text="$1"
  shift
  if run template t "$chart" "$@"; then
    fail "$* was accepted"
  elif [[ $out != *"$text"* ]]; then
    fail "$* failed without naming ${text}: $out"
  fi
}

# deployment ARG...: the chart's Deployment alone, in $out; the helm test pod has its own limits
deployment() { succeeds template t "$chart" --show-only templates/deployment.yaml "$@"; }

has() { grep -qE -- "$1" <<<"$out"; }
# want PATTERN WHY / unwanted PATTERN WHY: a line of $out does, or does not, match
want() { has "$1" || fail "$2"; }
unwanted() { ! has "$1" || fail "$2"; }

# parent_chart ALIAS...: in $parent, a chart that depends on $chart once under each ALIAS
parent_chart() {
  local name="${chart##*/}" as
  parent="$tmp/parent-${name}-$#"
  mkdir -p "$parent/charts"
  cp -R "$chart" "$parent/charts/$name"
  printf '%s\n' 'apiVersion: v2' 'name: parent' 'version: 0.1.0' 'dependencies:' >"$parent/Chart.yaml"
  for as; do
    printf '  - name: %s\n    version: ">=0.0.0"\n    alias: %s\n' "$name" "$as" >>"$parent/Chart.yaml"
  done
}

# aliased ALIAS: the Deployment under ALIAS in $parent is named after it and has the imported values
aliased() {
  succeeds template t "$parent" --show-only "charts/$1/templates/deployment.yaml" || return 0
  want "^  name: \"t-$1\"\$" "the Deployment under the alias $1 is not named t-$1"
  want "^ +app.kubernetes.io/name: \"$1\"\$" "the alias $1 is not the app name"
  want '^ +readOnlyRootFilesystem: true$' "the defaults of the library are not imported under the alias $1"
}

check_aliases() {
  local names
  parent_chart first
  aliased first
  if succeeds template t "$parent"; then
    names="$(grep -E '^  name:' <<<"$out" || true)"
    ! grep -qvE '^  name: "?t-first(-config|-test)?"?$' <<<"$names" ||
      fail "under an alias, an object is not named after it: $names"
  fi
  # Helm 3 stops with a nil pointer on the second alias, as it uses import-values
  if [[ $helm_version != v3.* ]]; then
    parent_chart first second
    aliased first
    aliased second
  fi
}

check_chart() {
  chart="$1"
  checked=$((checked + 1))
  succeeds dependency build --skip-refresh "$chart" || return 0

  succeeds template t "$chart" || true
  succeeds lint --strict "$chart" || true

  rejects replicaCont --set replicaCont=2
  rejects repositry --set image.repositry=x
  rejects replicaCount --set-string replicaCount=two

  if deployment --set replicaCount=2; then
    want '^  replicas: 2$' '--set replicaCount=2 does not give two replicas'
  fi
  # Both must be there by default, or removing them proves nothing.
  if deployment; then
    want '^ +startupProbe:$' 'no startupProbe by default'
    want '^ +limits:$' 'no resources.limits by default'
  fi
  if deployment --set startupProbe=null; then
    unwanted 'startupProbe' '--set startupProbe=null keeps the probe'
    want '^ +livenessProbe:$' '--set startupProbe=null removes livenessProbe too'
  fi
  if deployment --set resources.limits=null; then
    unwanted '^ +limits:' '--set resources.limits=null keeps the limits'
    want '^ +requests:$' '--set resources.limits=null removes the requests too'
  fi

  if succeeds show values "$chart"; then
    want '^image:$' 'helm show values does not print the values of the chart'
    unwanted '^[[:space:]]*exports:' 'helm show values prints exports'
  fi

  check_aliases
}

if [[ $helm_version == v3.* ]]; then
  echo "SKIP two aliases of one chart: helm ${helm_version} cannot render them with import-values"
fi

check_chart "$fixture"
# What only the fixture can show: what the library's defaults give, and its other mode.
if deployment; then
  want "image: \"${fixture_image}\"" 'the values of the chart do not replace the imported image'
  want '^ +readOnlyRootFilesystem: true$' 'the security context of the library is not imported'
fi
if deployment --set mode=supergateway --set command=dummy-server; then
  want '^ +- "--stdio"$' 'supergateway mode does not render the supergateway container'
  want '^ +- "dummy-server"$' 'supergateway mode does not pass the command'
fi
rejects 'command is required in supergateway mode' --set mode=supergateway

products=0
for dir in "$charts"/*/; do
  dir="${dir%/}"
  name="${dir##*/}"
  if [[ ! -f $dir/Chart.yaml || $name == mcp-server ]] || grep -qE '^type: *library' "$dir/Chart.yaml"; then
    continue
  fi
  cp -R "$dir" "$tmp/$name"
  rm -rf "$tmp/$name/charts"
  check_chart "$tmp/$name"
  products=$((products + 1))
done

if ((failures)); then
  echo "test-product-chart-values: ${failures} failed"
  exit 1
fi
echo "test-product-chart-values: all passed (${checked} charts, ${products} of them product charts," \
  "helm ${helm_version})"
