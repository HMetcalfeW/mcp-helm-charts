# AGENTS.md

Instructions for AI coding agents working in this repository, and a summary of its
conventions for people. Claude Code reads this file through `CLAUDE.md`; Codex reads it
directly. Section 9 says which git rules apply to whom.

## 1. Overview

This repository holds Helm charts for Model Context Protocol (MCP) servers: `mcp-server`, a
generic chart that wraps a stdio server with supergateway or runs a native HTTP server, and
`atlassian`, a chart for the Atlassian MCP server. Charts are published when a change merges
to `main`: chart-releaser builds each chart version, serves it from GitHub Pages, and
Artifact Hub lists it.

## 2. Commands

```bash
make ci                              # local gate: lint + helm-unittest + script tests + skill and preset checks. Run before saying done.
make lint                            # helm lint + shellcheck
make test CHART=<chart>              # helm-unittest for one chart (omit CHART for all)
make test-scripts                    # stubbed regression tests for scripts/
make check-skills                    # test the skill checker, then check .agents/skills and .claude/skills
make check-presets                   # test the preset checker, then lint, render and check every chart preset (needs ruby)
make template CHART=atlassian        # render a chart (fails for mcp-server, see below)
make ct-lint                         # chart-testing lint; enforces the version increment (needs ct)
make kind-test CHART=<chart>         # creates a local kind cluster and installs the chart
make kind-teardown                   # deletes that kind cluster
make smoke-test CHART=atlassian      # end-to-end with real credentials from .env
```

- `mcp-server` fails on defaults by design (`command` is required), so `make template` and
  `make kind-test` fail for it, because neither passes a values file. Render it with
  `helm template test charts/mcp-server -f charts/mcp-server/ci/install-values.yaml`.
- Run `make kind-test`, `make kind-teardown` and `make smoke-test` only when the maintainer
  asks. `make smoke-test` uses real credentials: never read, print or commit `.env`.
- `.github/workflows/lint-test.yaml` is the authority on tool versions. It pins Helm and
  helm-unittest; chart-testing follows the default of `helm/chart-testing-action@v2`. Local
  versions can differ. A missing tool is a stop: name it and its install command; do not
  work around it.
- `make ci` does not run everything CI does. It skips `ct lint` (the version-increment
  check), the Trivy scans (rendered-manifest misconfiguration, plus vulnerabilities and
  secrets across the tree) and `ct install` on kind. For any change under `charts/`, also
  run `make ct-lint`; it needs `ct` and a fetched `origin/main` to compare against. Say
  which of these you could not run.
- If `README.md` or `CONTRIBUTING.md` disagree with this file about a command (for example
  `make template CHART=mcp-server`, which fails), this file reflects the current tree.

## 3. Repo layout

This is the target layout for a chart. `atlassian` and `mcp-server` both match it.

```
charts/<chart>/
  Chart.yaml  values.yaml  values.schema.json  README.md  .helmignore
  templates/    chart templates and NOTES.txt
  tests/        helm-unittest suites, one per template
  ci/           install-values.yaml for ct lint and ct install
scripts/        shared helpers and scripts/smoke-test-<chart>.sh
scripts/tests/  regression tests for the scripts, with stubs
.github/        workflows, PR template, CODEOWNERS
```

## 4. Chart rules

- Run as non-root UID and GID 10001, drop ALL capabilities, set `readOnlyRootFilesystem`
  with `emptyDir` mounts for writable paths, use seccomp `RuntimeDefault`, and disable
  privilege escalation.
- Credentials go only through a Secret or `existingSecret`. Never put one in a ConfigMap,
  container args or a `--set` example.
- Use TCP probes on a named port unless upstream documents an HTTP health path.
- Defaults are a single replica, a `ClusterIP` Service and no ingress.
- `values.schema.json` must cover every new or changed value, and new objects are closed
  (`additionalProperties: false`). Existing schemas do not meet this yet: neither chart
  closes its root object, `mcp-server` has no entries for `imagePullSecrets`, the three
  probes, `podAnnotations`, `podLabels`, `podSecurityContext`, `securityContext`,
  `nodeSelector`, `tolerations` or `affinity`. Do not close those gaps in an unrelated change.
  `atlassian` does not support `podLabels`, `nodeSelector`, `tolerations` or `affinity` yet;
  adding one means `values.yaml`, the template, the schema and tests together.
- Name scripts and workflows by chart (`scripts/smoke-test-<chart>.sh`), never generically.
- The full scaffold for a new chart is in [CONTRIBUTING.md](CONTRIBUTING.md).

## 5. Testing

- Every behaviour change ships a positive test and a negative test.
- One helm-unittest suite per template, at `charts/<chart>/tests/<template>_test.yaml`.
  `mcp-server` has two more: `deployment_defaults_test.yaml`, for the empty `command` default
  that `deployment_test.yaml` overrides suite-wide, and `extra_ports_test.yaml`, for
  `extraPorts` across the Deployment and Service.
- For new and changed tests, negative cases use `failedTemplate`: one for each `required`
  or `fail` path and one for each schema rejection. `mcp-server`'s suites use it;
  `atlassian`'s do not yet. Do not backfill them in an unrelated change.
- `mcp-server` has two modes, supergateway and native. They are separate output paths; test both.
- A script change gets a case under `scripts/tests/`.
- Test credentials are obvious dummies, never real or token-shaped values.

## 6. Versions and changelog

- Any change under `charts/<name>/` bumps that chart's `version` in `Chart.yaml` (SemVer),
  because `ct lint` enforces the increment. Never reuse a version.
- Rewrite `artifacthub.io/changes` for that version only. Use the structured `kind` and
  `description` form already in each `Chart.yaml`. The kinds are `added`, `changed`,
  `deprecated`, `removed`, `fixed` and `security`.
- Going forward, `appVersion` tracks the default image and changes only when the image does.
  `mcp-server` does not follow this today: its `appVersion` is `"latest"` while its default
  image tag is `3.4.1-uvx`. Do not "fix" that in an unrelated change.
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
- Use conventional commits with a scope, such as `fix(atlassian): ...`, with a first line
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

See [ROADMAP.md](ROADMAP.md) for the charts planned next.

## 12. Skills

Skills live in `.agents/skills/<name>/`, where Codex reads them. Claude Code reads them
through `.claude/skills/<name>`, a relative symlink to `../../.agents/skills/<name>`.
`make check-skills` checks the structure and links, then validates each `SKILL.md` with Ruby's
YAML parser (`scripts/check-skills-yaml.rb`), which also scans every file in a skill directory,
not only `SKILL.md`, for invalid UTF-8, CR and hidden characters. It needs `ruby`, which ships with macOS; on
Debian and Ubuntu run `apt install ruby`.

- `verify-upstream`: before using any fact about an upstream image or server (existence,
  tag, digest, transport, port, env vars). Anything unconfirmed is `UNVERIFIED`.
- `add-chart`: when the maintainer asks for a new per-server chart. It runs `verify-upstream`.
- `release-chart`: to bump a chart version, write `artifacthub.io/changes` and hand off.

Edit the files under `.agents/skills/`. Never replace a link with a copy of the skill.
