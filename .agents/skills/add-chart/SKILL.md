---
name: add-chart
description: "Add a new per-server Helm chart under charts/ for an MCP server image. Use when the maintainer asks to add, create, scaffold or implement a chart for a named server such as mcp/<name> or a ROADMAP.md entry. Runs verify-upstream first, scaffolds the chart with closed schema, secure defaults and negative tests, and wires README, ROADMAP, smoke test and workflow. Stops if the upstream is stdio-only or the maintainer did not ask for this chart."
license: Apache-2.0
compatibility: "Needs helm, helm-unittest and shellcheck on PATH, plus the network access verify-upstream needs (hub.docker.com, raw.githubusercontent.com, github.com). ct is optional. Works in Claude Code and Codex."
---

# add-chart

Create one new chart in `charts/<chart>/` from verified upstream facts. Read `AGENTS.md`
first; it owns the commands and the git rules. `CONTRIBUTING.md` owns the scaffold layout.

This skill describes today's tree. Once a shared base chart exists in this repository, its
scaffold steps are obsolete: stop and ask the maintainer how new charts are built then.

## Stop conditions

Check these before any file is written. Each is a stop: report it and ask.

- **The maintainer did not ask for this specific chart.** A roadmap row is not a request.
- **A shared base chart already exists** in `charts/`. This skill predates it.
- **The upstream is stdio-only**, meaning the image cannot serve HTTP at all. The
  `mcp-server` chart runs `supercorp/supergateway` with an `npx` or `uvx` command, not the
  `mcp/<name>` image, so a per-server chart has no supported path for such an image. Use
  `mcp-server` for it instead. An image that defaults to stdio but can serve HTTP when an
  environment variable or flag selects it is acceptable: the chart must then set that
  transport explicitly, in `values.yaml` and in the rendered container.
- **`verify-upstream` ends with a blocking `UNVERIFIED` fact** (image, tag, transport, port,
  credentials).
- **The server cannot reach Ready without real credentials** (see step 8).
- A tool is missing: name it and its install command; do not work around it.

## Steps

1. **Check the stops above.** Work in a git worktree of its own.
2. **Run `verify-upstream`** for `mcp/<name>`. Carry its output block into the PR body, under
   "Upstream verification". These rows of the block feed `Chart.yaml`: `home` is the tree
   URL of the "Source directory" row at the "Upstream repo" commit
   (`<repo>/tree/<commit>/<directory>`), or the repo URL when the source directory is the
   repository root. `sources` lists the image page from the "CHART.YAML" line, then that
   `home` URL, then the repo URL if it differs. If any of these is `UNVERIFIED`, stop.
3. **Scaffold** per `CONTRIBUTING.md` section 1. From `charts/atlassian` you may reuse
   the `_helpers.tpl` patterns, the checksum annotation pattern, the test layout and the
   security contexts. Everything specific to the server (ports, flags, env vars, transport,
   paths, probes) comes from the `verify-upstream` block, never from atlassian. It does not
   yet follow every rule below, so do not copy a pattern you have not checked against them.
4. **`Chart.yaml`**: `version: 0.1.0`. `appVersion` and the default `image.tag` come from
   the verified tag; if upstream publishes only `latest`, use `latest` and say so in the PR.
   Set `home` and `sources` as in step 2, and `maintainers`. Add the Artifact Hub
   annotations the other charts carry (`category`, `license`, `links`, and `images` when the
   image is fixed), with `artifacthub.io/changes` as one entry: `kind: added`.
5. **`values.yaml` and `values.schema.json`.** Close the schema: `additionalProperties: false`
   at the root and on every object the chart defines, `minLength: 1` on image fields, an
   `enum` for transport. Kubernetes pass-through objects (`podSecurityContext`,
   `securityContext`, probes, `resources`, `nodeSelector`, `tolerations`, `affinity` and the
   like) may be plain `{"type": "object"}`, because Kubernetes defines their keys. Every
   value in `values.yaml` appears in the schema.
6. **Templates** follow the rules in the next section. Secrets come from a Secret the chart
   creates or from `existingSecret`, never from a ConfigMap, container args or defaults.
7. **Tests**, one suite per template at `tests/<template>_test.yaml`: positive cases, plus
   `failedTemplate` for every `required`/`fail` path, for an unknown key and for a bad enum
   value. Test credentials are obvious dummies, not token-shaped.
8. **`ci/install-values.yaml`** with dummy credentials. If the server cannot reach Ready
   with dummies, stop and ask; do not add real values and do not weaken the probe.
9. **Chart README**: `existingSecret` shown first; no secret in any `--set` example; a
   parameters table that matches `values.yaml`; the server's egress destinations; links to
   the image and upstream repo.
10. **Repo wiring**: set the chart's `ROADMAP.md` status to `released` (the merge is the
    release). If `ROADMAP.md` has no row for it, add one with status `released` in the
    fitting priority table. Add the chart to the root `README.md` chart table and to the
    chart dropdown in `.github/ISSUE_TEMPLATE/bug_report.yml`. Add
    `scripts/smoke-test-<chart>.sh` and `.github/workflows/smoke-test-<chart>.yaml` per
    `CONTRIBUTING.md` sections 4 and 5; read the atlassian smoke script and workflow first.
    A smoke script that only composes functions from `scripts/test-helpers.sh` needs no new
    test under `scripts/tests/`; any new logic in a script does.
11. **Verify**: `make ci`; `make ct-lint` if `ct` is installed. Do not run `make kind-test`
    or `make smoke-test` unless the maintainer asked. Then hand off or open a draft PR per
    `AGENTS.md`. Agents never merge, tag or publish.

## Template rules

These apply to every new chart from the first commit.

- **Schema is closed**: no object accepts keys the chart does not read.
- **ServiceAccount** sets `automountServiceAccountToken: false`, and so does the pod spec.
- **Probes are `tcpSocket` on a named port by default.** `httpGet` is allowed only on a
  health path that the `verify-upstream` block shows is defined in upstream code at the
  verified commit (file and line recorded). If you use one, say in the PR that the probe
  needs confirmation on a kind install.
- **Fail on missing mandatory config**: `required` or `fail` with a message that names the
  value, so an install without credentials or URLs errors instead of starting broken. Each
  such path has a `failedTemplate` test.
- **Config checksums hash the rendered templates**, such as
  `{{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}`, not a subset
  of values, so any change to the rendered ConfigMap or Secret rolls the pods. Skip the
  Secret checksum when `existingSecret` is used.
- **Quote map keys** that come from values or contain dots, dashes or slashes, such as
  `index .Values.x "some-key"` and `"app.kubernetes.io/name": ...`.
- **Security context**: UID and GID 10001, non-root, drop ALL, `readOnlyRootFilesystem` with
  `emptyDir` mounts for each path the upstream writes to, seccomp `RuntimeDefault`, no
  privilege escalation.
- **Defaults**: one replica, `ClusterIP`, no ingress.
- **NetworkPolicy-ready, without the policy**: stable selector labels, one named port, and
  the server's egress destinations listed in the chart README. Do not add a NetworkPolicy
  template; the repository has not defined a shared shape for one.
- Per-file detail: [references/chart-checklist.md](references/chart-checklist.md).

## Done when

- `make ci` passes with the new chart present.
- The PR body holds the `verify-upstream` block, and no secret appears anywhere.
- The handoff lists what was not run (`ct`, kind, smoke) and every `UNVERIFIED` fact.
- The PR flags for kind-install confirmation: the container user and writable paths (the
  chart assumes UID/GID 10001 and a `/tmp` `emptyDir` when upstream does not say), and any
  `httpGet` probe.
