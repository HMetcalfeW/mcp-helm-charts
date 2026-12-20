# Chart checklist

Per-file detail for `add-chart`. Tick each line before `make ci`. `<chart>` is the chart
name; `<port-name>` is the named container port.

## Chart.yaml

- [ ] `apiVersion: v2`, `type: application`, `version: 0.1.0`
- [ ] `appVersion` equals the verified tag (or `latest`, said plainly in the PR)
- [ ] `home` and `sources` are real URLs taken from the `verify-upstream` block
- [ ] `maintainers` entry matches the existing charts
- [ ] annotations: `artifacthub.io/category`, `artifacthub.io/license`, `artifacthub.io/links`,
      `artifacthub.io/images` (fixed image), and `artifacthub.io/changes` with exactly one
      `kind: added` entry
- [ ] no `containsSecurityUpdates` on a first release

## values.yaml and values.schema.json

- [ ] `image.name`, `image.tag`, `image.pullPolicy`; the default tag is the verified tag
- [ ] `server.transport` and `server.port` from the verified upstream facts
- [ ] `config.*` holds non-secret settings only; `secrets.*` and `secrets.existingSecret`
      hold credentials; no default credential value
- [ ] `podSecurityContext` and `securityContext` as in `AGENTS.md`
- [ ] schema: `additionalProperties: false` at the root and on every object the chart
      defines, including nested ones such as `serviceAccount`, `server` and `secrets`
- [ ] Kubernetes pass-through objects (`podSecurityContext`, `securityContext`, probes,
      `resources`, `nodeSelector`, `tolerations`, `affinity` and the like) may be
      `{"type": "object"}`; Kubernetes defines their keys, the chart does not
- [ ] schema: `required` lists the mandatory values; `minLength: 1` on image fields;
      `enum` on transport and pullPolicy
- [ ] every key in `values.yaml` is in the schema, and the reverse

## templates/

- [ ] `_helpers.tpl`: `fullname`, `labels`, `selectorLabels`, `image`, `serviceAccountName`
- [ ] `deployment.yaml`: checksums of rendered ConfigMap and Secret templates; named port;
      `tcpSocket` startup, liveness and readiness probes by default (`httpGet` only on an
      upstream-defined health path verified at the commit, noted in the PR as needing a kind
      install to confirm); `automountServiceAccountToken: false`
      in the pod spec; `emptyDir` for `/tmp` and every upstream-writable path; `envFrom` or
      `env` reads the Secret by name (`existingSecret` or the chart's own)
- [ ] `secret.yaml`: skipped when `existingSecret` is set
- [ ] `configmap.yaml`: no credential, including URLs that embed one
- [ ] `service.yaml`: `ClusterIP`, port name matches the container port
- [ ] `serviceaccount.yaml`: `automountServiceAccountToken: false`
- [ ] `NOTES.txt`: how to reach the service; no secret printed
- [ ] every `required`/`fail` message names the value to set

## tests/

- [ ] one `<template>_test.yaml` per template, `suite:` and `templates:` set
- [ ] positive: defaults render; labels; ports; probes are `tcpSocket`; security context;
      `automountServiceAccountToken` is `false`; `existingSecret` skips the Secret
- [ ] negative: `failedTemplate` for each mandatory-value path
- [ ] negative: `failedTemplate` for an unknown top-level key and an unknown nested key
- [ ] negative: `failedTemplate` for a bad enum value and an empty image field
- [ ] dummy credentials are not token-shaped (CI's secret scan reads the whole tree)

## helm-unittest tips

- A deployment suite whose checksum annotations `include` other templates (the ConfigMap
  and Secret) must list those templates under `templates:`, and each test sets `template:`
  to say which file it asserts on.
- NOTES.txt is not YAML: assert on it with `matchRegexRaw`, not path-based assertions.
- `fail` and `required` messages appear as INFO "funcMap fail" lines in `helm lint` on the
  default values. That is expected, not a lint failure.

## ci/install-values.yaml

- [ ] dummy values for every `required` value
- [ ] relaxed `startupProbe` if the image pull is slow on CI runners
- [ ] small `resources` requests and limits

## README.md

- [ ] install example uses `existingSecret` first
- [ ] no secret value in any `--set` example; credentials only through `existingSecret`
      (or the chart's Secret value in a values file the reader creates)
- [ ] parameters table matches `values.yaml` row for row
- [ ] egress destinations the server needs (hosts and ports)
- [ ] links to the image and the upstream repository

## Repo wiring

- [ ] `ROADMAP.md` row set to `released`; if there is no row, add one with status
      `released` in the fitting priority table
- [ ] root `README.md` chart table row added
- [ ] `.github/ISSUE_TEMPLATE/bug_report.yml` chart dropdown option added
- [ ] `scripts/smoke-test-<chart>.sh` (executable, chart-scoped) reusing `scripts/test-helpers.sh`
- [ ] if the script only composes `scripts/test-helpers.sh` functions it needs no new test;
      any new logic gets a case under `scripts/tests/`
- [ ] `.github/workflows/smoke-test-<chart>.yaml` (`workflow_dispatch`, secrets from Actions)
- [ ] `scripts/tests/` case if a script changed

## Gate

- [ ] `make ci`
- [ ] `make ct-lint` (if `ct` is installed)
- [ ] PR body: summary, `verify-upstream` block, tests run, what was not run
