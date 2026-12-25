# AGENTS.md

Instructions for AI coding agents working in this repository, and a summary of its
conventions for people. Claude Code reads this file through `CLAUDE.md`; Codex reads it
directly. Section 9 says which git rules apply to whom.

## 1. Overview

This repository holds Helm charts for Model Context Protocol (MCP) servers. It has one chart,
`mcp-server`, a generic chart that wraps a stdio server with supergateway or runs a native HTTP
server. A merge to `main` that raises a chart's version starts the Release Charts workflow. It
runs the full test suite and waits for the maintainer to approve the `release` environment.
Chart-releaser publishes the archive and its provenance to GitHub Releases and updates the
GitHub Pages index. GHCR holds the same files with a Cosign-signed manifest, and Artifact Hub
lists the chart.

## 2. Commands

```bash
make ci                              # local gate: lint + helm-unittest + script tests + skill, preset and release notes checks. Run before saying done.
make lint                            # helm lint + shellcheck
make test CHART=<chart>              # helm-unittest for one chart (omit CHART for all)
make test-mcp-check                  # run the mcp-server helm test script against a mock server (needs node)
make test-alias                      # test mcp-server as an aliased dependency
make test-install-charts             # test the kind install and upgrade script against stubs (needs jq)
make test-list-unpublished-charts    # test the script the release workflow finds new chart versions with (needs ruby)
make test-summarize-unpublished-charts  # test the script that writes the release run's summary (needs ruby)
make test-publish-chart-oci          # test the script that publishes and signs a chart on GHCR (needs ruby)
make test-package-unpublished-charts  # test the script that packages what the release workflow uploads (needs ruby)
make test-chart-provenance           # test Helm signing and provenance metadata (needs gpg and ruby)
make test-set-release-notes          # test the script that sets each GitHub release's notes (needs ruby)
make check-skills                    # test the skill checker, then check the skills and agent instructions (needs ruby)
make check-presets                   # test the preset checker, then lint, render and check every chart preset (needs ruby)
make check-release-notes             # test the notes checker, then check each chart version has release notes (needs ruby)
make template CHART=mcp-server       # render a chart, with its ci/install-values.yaml if present
make ct-lint                         # chart-testing lint; enforces the version increment (needs ct)
make kind-test CHART=<chart>         # creates a local kind cluster and installs the chart
make kind-teardown                   # deletes that kind cluster
```

- `mcp-server` fails on defaults by design (`command` is required), so `make template` and
  `make kind-test` pass the chart's `ci/install-values.yaml`. Render native mode with
  `helm template test charts/mcp-server -f charts/mcp-server/ci/native-values.yaml`.
- Run `make kind-test` and `make kind-teardown` only when the maintainer asks.
- `.github/workflows/lint-test.yaml` is the authority on tool versions. It pins Helm,
  helm-unittest and Trivy; chart-testing follows the default of the pinned
  `helm/chart-testing-action`. Local versions can differ. A missing tool is a stop: name it
  and its install command; do not work around it.
- Workflows pin every action by full commit SHA, with the version in a comment. Dependabot
  updates them.
- `make ci` does not run everything CI does. It skips `ct lint` (the version-increment
  check), the Trivy scans (rendered-manifest misconfiguration, plus vulnerabilities and
  secrets across the tree), the second Helm version of the `make-ci` matrix, `ct install` on
  kind, and two jobs that run on kind with Helm 3 and 4: `install-matrix` (every
  `ci/*-values.yaml` in a `restricted` namespace) and `upgrade` (from the newest published
  chart). For any change under `charts/`, also run `make ct-lint`; it needs `ct` and a
  fetched `origin/main` to compare against. Say which of these you could not run.
- `ci-ok` is the required check on `main`, and a branch must be up to date with `main` to
  merge. The check runs on every PR and passes only when every other job in `lint-test.yaml`
  succeeded; add a new job to its `needs`.
- If `README.md` or `CONTRIBUTING.md` disagree with this file about a command, this file
  reflects the current tree.

## 3. Repo layout

This is the target layout for a chart. `mcp-server` matches it.

```
charts/<chart>/
  Chart.yaml  values.yaml  values.schema.json  README.md  .helmignore
  templates/    chart templates and NOTES.txt
  files/        scripts that templates embed, if any
  tests/        helm-unittest suites, one per template
  ci/           *-values.yaml files that CI installs; install-values.yaml is the basic one
  presets/      optional values files, one per named server
docs/releases/  release notes, <chart>-<version>.md, one per chart version
scripts/        repository check scripts
scripts/tests/  regression tests for the scripts, and chart tests that helm-unittest cannot express
.github/        workflows, PR template, CODEOWNERS
```

A preset is `presets/<name>.yaml` (lower case, digits and `-`): one YAML document with
`mode: native`, every image pinned by version tag and `sha256` digest, and no credentials.
Each has a `tests/preset_<name>_test.yaml` suite and a `ci/preset-<name>-values.yaml`
symlink to it, so CI installs it. `make check-presets` enforces the mode and the pins.

## 4. Chart rules

- Run as non-root UID and GID 10001, drop ALL capabilities, set `readOnlyRootFilesystem`
  with `emptyDir` mounts for writable paths, use seccomp `RuntimeDefault`, and disable
  privilege escalation.
- Credentials go only through a Secret or `existingSecret`. Never put one in a ConfigMap,
  container args or a `--set` example.
- Use TCP probes on a named port unless upstream documents an HTTP health path.
- Defaults are a single replica, a `ClusterIP` Service and no ingress.
- `values.schema.json` must cover every new or changed value, and new objects are closed
  (`additionalProperties: false`). The `mcp-server` schema closes its root and the objects
  the chart defines. Objects that hold Kubernetes' or the user's own keys, such as `env`,
  `resources` and the probe handlers, stay open. Its root also allows `global` and `enabled`,
  so the chart works as a dependency.
- Name chart-specific scripts and workflows by chart, never generically.
- The full scaffold for a new chart is in [CONTRIBUTING.md](CONTRIBUTING.md).

## 5. Testing

- Every behaviour change ships a positive test and a negative test.
- One helm-unittest suite per template, at `charts/<chart>/tests/<template>_test.yaml`.
  `mcp-server` has more: `deployment_defaults_test.yaml`, for shipped defaults that other
  suites override suite-wide, `extra_ports_test.yaml`, for `extraPorts` across the Deployment
  and Service, `values_schema_test.yaml`, for the closed schema, `common_labels_test.yaml`,
  for `commonLabels` on every object, and `preset_<name>_test.yaml`, one per preset.
  `helm-test_test.yaml` covers the `helm test` pod, and `make test-mcp-check` runs the script it
  embeds, `files/mcp-check.js`.
- For new and changed tests, negative cases use `failedTemplate`: one for each `required`
  or `fail` path and one for each schema rejection. `mcp-server`'s suites use it.
- `mcp-server` has two modes, supergateway and native. They are separate output paths; test both.
- A script change gets a case under `scripts/tests/`.
- Test credentials are obvious dummies, never real or token-shaped values.

## 6. Versions and changelog

- Any change under `charts/<name>/` bumps that chart's `version` in `Chart.yaml` (SemVer),
  because `ct lint` enforces the increment. Never reuse a version.
- A new version needs `docs/releases/<name>-<version>.md`, written for users: highlights,
  upgrade steps and breaking changes. It becomes the GitHub release's text.
- Rewrite `artifacthub.io/changes` for that version only. Use the structured `kind` and
  `description` form already in each `Chart.yaml`. The kinds are `added`, `changed`,
  `deprecated`, `removed`, `fixed` and `security`.
- `appVersion` tracks the default image and changes only when the image does. For `mcp-server`
  it is the supergateway version in the default image tag.
- Set `artifacthub.io/containsSecurityUpdates: "true"` only on a version that fixes a
  security issue, and remove it in the next version unless that one is also a security fix.

## 7. Images and upstream facts

- Use official images only: the upstream project's own image or Docker's `mcp/` namespace.
- Never guess or fabricate a tag, digest, URL, version, environment variable or flag. Verify
  it from the registry and the upstream repository, and record the source.
- If a fact cannot be verified, stop and say so.

## 8. Secrets

Keep secrets out of values examples, args, tests, docs, commits and logs. CI's Trivy scan
reads the whole tree, so token-shaped example strings fail it. If you find a secret, stop
and tell the maintainer.

## 9. Git and pull requests

**Agents working for the maintainer:**

- By default, stage the work and hand back the commit commands.
- For a requested PR: branch from a fresh `origin/main`, commit with
  `git commit -S --signoff`, push your own branch and open it with `gh pr create --draft`.
  If the maintainer asks for work stacked on another open PR, branch from that PR's branch
  instead and merge (not rebase) its updates.
- The maintainer squash-merges PRs: `main` requires linear history and signed commits. Once
  a stacked PR's parent has squash-merged, retarget the child with
  `gh pr edit <n> --base main` and merge `origin/main` into the child branch (merge, not
  rebase), so its diff shrinks to its own files.
- Never push to `main`, force-push, tag, merge a PR or approve one.
- A merge that raises a chart version starts the Release Charts workflow. Never start, re-run
  or enable it yourself, and never approve or reject its `release` deployment; the maintainer
  does that.
- Use conventional commits with a scope, such as `fix(mcp-server): ...`, with a first line
  under 72 characters.
- No `Co-Authored-By` trailers and no "Generated with" lines.
- Use one git worktree per task.
- Say plainly what failed, what was skipped and what is unverified.

**Outside contributors** (people, with or without an agent): fork the repository, branch,
and open a PR from your fork. Follow [CONTRIBUTING.md](CONTRIBUTING.md) and the PR template.
The maintainer merges.

## 10. Local queue

Maintainer checkouts only; others can skip this section. A maintainer checkout may hold a
`.workstreams/` directory. Read its `README.md` before
starting work, change it only through the `ws` command, and never commit it.

## 11. Planned work

See [ROADMAP.md](ROADMAP.md) for planned work.

## 12. Skills

Skills live in `.agents/skills/<name>/`, where Codex reads them. Claude Code reads them
through `.claude/skills/<name>`, a relative symlink to `../../.agents/skills/<name>`.
`make check-skills` checks that each skill has a `SKILL.md` and its link, and that the
frontmatter is YAML with a `name` equal to the folder name and a `description` of at most 1,024
characters. It also rejects invalid UTF-8, CR and other hidden characters in `AGENTS.md`,
`CLAUDE.md` and every file under `.agents/` that git tracks or would add. It needs `ruby`, which
ships with macOS; on Debian and Ubuntu run `apt install ruby`.

- `verify-upstream`: before using any fact about an upstream image or server (existence,
  tag, digest, transport, port, env vars). Anything unconfirmed is `UNVERIFIED`.
- `add-chart`: when the maintainer asks for a new per-server chart. It runs `verify-upstream`.
- `release-chart`: to bump a chart version, write `artifacthub.io/changes` and hand off.

Edit the files under `.agents/skills/`. Never replace a link with a copy of the skill.
