# AGENTS.md

Instructions for AI coding agents working in this repository, and a summary of its
conventions for people. Claude Code reads this file through `CLAUDE.md`; Codex reads it
directly. Section 9 says which git rules apply to whom.

## 1. Overview

This repository is a catalogue of Helm charts for Model Context Protocol (MCP) servers:

- `mcp-common`, a library chart that holds every template and default once. It cannot be
  installed.
- `mcp-server`, the generic chart built on it, which wraps a stdio server with supergateway or
  runs a native HTTP server.
- A product chart per server, `<name>-mcp`, built on the same library: `argocd-mcp`,
  `atlassian-mcp`, `clickhouse-mcp`, `github-mcp`, `mongodb-mcp`, `neo4j-mcp`, `perses-mcp`
  and `toolbox-mcp`.

A merge to `main` that raises a chart's version starts the Release Charts workflow. It runs the
full test suite and waits for the maintainer to approve the `release` environment.
Chart-releaser publishes each new archive and its provenance to GitHub Releases and updates the
GitHub Pages index. GHCR holds the same files with a Cosign-signed manifest, and Artifact Hub
lists the charts. After each release, and daily, the newest stable version of each published chart,
or the one that the release published, is compared with its release tag, and the application charts
are installed on kind.

`images/` holds this repository's own unofficial repackaging of upstream software,
`mcp-atlassian` and `helm-test-node`. A merge to `main` that changes it starts the Publish
Hardened Images workflow, which publishes each new tag to GHCR and signs it, with no approval
step. `atlassian-mcp` runs `mcp-atlassian`, and every installable chart's `helm test` pod runs
`helm-test-node`. [images/README.md](images/README.md) covers their rules and maintenance.

## 2. Commands

```bash
make ci                              # local gate: lint + helm-unittest + script tests + skill, preset, shared file, product values, release notes and hardened image checks. Run before saying done.
make chart-dependencies              # helm dependency build for each chart; lint, test and template run it
helm dependency update charts/<chart>  # after a change to the chart's dependency pin; writes Chart.lock
make sync-shared-chart-files         # write the shared and generated files (section 3; needs ruby)
make check-shared-chart-files        # test that script, then fail on a shared file or pin that is out of step (needs ruby)
make test-product-chart-values       # check the product charts' values with the real helm binary
make lint                            # helm lint + shellcheck
make test CHART=<chart>              # helm-unittest for one chart (omit CHART for all)
make test-mcp-check                  # run the mcp-server helm test script against a mock server (needs node)
make test-alias                      # test mcp-server as an aliased dependency
make test-install-charts             # test the kind install and upgrade script against stubs (needs jq)
make test-pull-published-charts      # test the script that compares published charts with their tags (needs helm, git, jq and ruby)
make test-list-unpublished-charts    # test the script the release workflow finds new chart versions with (needs ruby)
make test-summarize-unpublished-charts  # test the script that writes the release run's summary (needs ruby)
make test-publish-chart-oci          # test the script that publishes and signs a chart on GHCR (needs ruby)
make test-package-unpublished-charts  # test the script that packages what the release workflow uploads (needs ruby)
make test-chart-provenance           # test Helm signing and provenance metadata (needs gpg and ruby)
make test-set-release-notes          # test the script that sets each GitHub release's notes (needs ruby)
make test-check-chart-images         # test the script the weekly checks scan and compare the pinned images with (needs ruby and jq)
make test-list-chart-images          # test the script the weekly checks list the pinned images with (needs ruby)
make test-write-vulnerability-reports  # test the script that writes the vulnerability report pages (needs ruby)
make test-publish-vulnerability-reports  # test the script that puts those pages on the reports branch (needs git, jq and ruby)
make test-report-scheduled-failure   # test the script that opens and closes a failed scheduled check's issue (needs jq)
make test-list-image-releases        # test the script that lists newer releases of a pinned image (needs jq and ruby)
make test-record-image-release       # test the script that records each release on an issue (needs jq and ruby)
make test-propose-image-update       # test the script that puts an image update on a branch (needs git, jq and ruby)
make test-update-chart-image         # test the script that moves every chart to a new image (needs helm, git and ruby)
make check-skills                    # test the skill checker, then check the skills and agent instructions (needs ruby)
make check-presets                   # test the preset checker, then lint, render and check every chart preset (needs ruby)
make check-release-notes             # test the notes checker, then check each chart version has release notes (needs ruby)
make check-hardened-images           # check the rules for every image under images/ and the workflows' helper image pins (no Docker)
make test-publish-hardened-image     # test the script that publishes and signs a hardened image, against stubs
make test-hardened-image IMAGE=<name>  # build an image for this platform and test it (needs Docker and node; not in make ci)
make test-hardened-image-rejections  # test that the image test rejects broken images (needs Docker; not in make ci)
make template CHART=mcp-server       # render a chart, with its ci/install-values.yaml if present
make ct-lint                         # chart-testing lint; enforces the version increment (needs ct)
make kind-test CHART=<chart>         # creates a local kind cluster and installs the chart
make kind-teardown                   # deletes that kind cluster
```

- `make chart-dependencies` rewrites `charts/*/charts/`. Do not run two targets that use it
  (lint, test, template, check-presets, test-alias, kind-test) at the same time in one
  worktree.
- `mcp-common` is a library: `make template` and `make kind-test` do not apply to it.
- `mcp-server` fails on defaults by design (`command` is required), so `make template` and
  `make kind-test` pass the chart's `ci/install-values.yaml`. Render native mode with
  `helm template test charts/mcp-server -f charts/mcp-server/ci/native-values.yaml`.
- Run `make kind-test` and `make kind-teardown` only when the maintainer asks.
- Three workflows run on a schedule and report failures on an issue: `weekly-checks.yaml` scans the
  pinned images, compares their tags with the pinned digests, checks Markdown links and publishes
  a vulnerability report per chart to the branch `reports`;
  `chart-image-updates.yaml` records newer image releases daily and, after 7 days, prepares an
  update branch with a link that opens the pull request;
  `published-charts-check.yaml` compares the newest stable version of each chart that the Helm
  repository serves with its release tag daily, installs the application charts on kind and runs
  `helm test`; older versions are not compared. Each release calls it too: for the charts it
  published it then takes those versions instead, and it writes no issue.
- The branch `reports` is generated: never edit it by hand and never delete it.
- `publish-hardened-images.yaml` runs on a push to `main` that changes `images/`, and by hand on
  `main`. Never start or re-run it yourself; the maintainer does that.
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
  chart). The kind installs leave out the library, `mcp-common`. It also skips the
  `hardened-images` job. On a PR that changes `images/`, a hardened image script or its test,
  `mcp-check.js`, `mock-mcp-server.js`, `print-mcp-tools.js` or `lint-test.yaml`, that job fails
  an image whose tag the base branch used with other contents, then builds, tests and
  Trivy-scans each image on amd64 and arm64. It runs `make test-hardened-image-rejections`
  once, in the `mcp-atlassian` job on arm64. On amd64 it also rehearses the publish of both
  platforms, unsigned, against a local registry. The job builds only on a pull request that
  touches those files. Its Trivy scan warns about a CRITICAL vulnerability with a fix and blocks
  nothing.
  For any change under `images/`, also run `make test-hardened-image IMAGE=<name>`; for a
  change to the image test, also run `make test-hardened-image-rejections`. For any change
  under `charts/`, also run `make ct-lint`; it needs `ct` and a fetched `origin/main` to
  compare against. Say which of these you could not run.
- `ci-ok` is the required check on `main`, and a branch must be up to date with `main` to
  merge. The check runs on every PR and passes only when every other job in `lint-test.yaml`
  succeeded; add a new job to its `needs`.
- If `README.md` or `CONTRIBUTING.md` disagree with this file about a command, this file
  reflects the current tree.

## 3. Repo layout

```
charts/mcp-common/    the library
  Chart.yaml  values.yaml (generated)  README.md  .helmignore
  templates/    _helpers.tpl and one _<object>.tpl per object: every named template
charts/mcp-server/    the generic chart, and the source of the shared files
  Chart.yaml  Chart.lock  values.yaml  values.schema.json  README.md  .helmignore
  templates/    one include line per object
  files/        scripts that templates embed
  tests/        helm-unittest suites, one per template and a few more
  ci/           *-values.yaml files that CI installs
  presets/      generated values files, one per preset
charts/<name>-mcp/    a product chart
  Chart.yaml  Chart.lock  values.yaml  README.md
  values.schema.json  .helmignore  templates/  files/      all generated
  tests/        defaults_test.yaml, values_schema_test.yaml, wrappers_test.yaml
  ci/           install-values.yaml, the basic one
docs/releases/  release notes, <chart>-<version>.md, one per chart version
images/<name>/  a hardened image: Dockerfile and tag; images/README.md covers them all
scripts/        repository check scripts
scripts/tests/  regression tests for the scripts, and chart tests that helm-unittest cannot express
.github/        workflows, PR template, CODEOWNERS
```

`make sync-shared-chart-files` writes the generated files. Never edit one by hand: edit its
source, run the target and commit both.

| Generated | Source |
|-----------|--------|
| `charts/mcp-common/values.yaml` | `charts/mcp-server/values.yaml` |
| `charts/<name>-mcp/values.schema.json`, `templates/`, `files/mcp-check.js`, `.helmignore` | the same files in `charts/mcp-server` |
| `charts/mcp-server/presets/<name>.yaml` | `charts/<name>-mcp/values.yaml` |

A preset is `presets/<name>.yaml` (lower case, digits and `-`): one YAML document with
`mode: native`, every image pinned by version tag and `sha256` digest, and no credentials.
`mcp-server` has them for `github`, `perses` and `toolbox`. Each is generated from the product
chart of that server, and has a `tests/preset_<name>_test.yaml` suite and a
`ci/preset-<name>-values.yaml` symlink to it, so CI installs it. `make check-presets` enforces
the mode and the pins.

## 4. Chart rules

- Every template and default lives once: templates in `charts/mcp-common/templates/`, defaults
  in `charts/mcp-server/values.yaml`. A product chart is values, tests and docs only, with no
  template of its own, and its name ends in `-mcp`.
- A chart depends on the library with `repository: file://../mcp-common` and the library's exact
  `version`, and commits its `Chart.lock`. Product charts set `import-values: [defaults]`, so
  their values stay flat; `mcp-server` does not.
- A product chart's `values.yaml` holds only what differs from the library. Its image is pinned
  by version tag and `sha256` digest, `appVersion` is that tag, or the `X.Y.Z` of an
  `X.Y.Z-r<N>` tag, and `artifacthub.io/images` lists it and the `helm test` image.
- Run as non-root UID and GID 10001, drop ALL capabilities, set `readOnlyRootFilesystem`
  with `emptyDir` mounts for writable paths, use seccomp `RuntimeDefault`, and disable
  privilege escalation.
- Credentials go only through a Secret or `existingSecret`. Never put one in a ConfigMap,
  container args or a `--set` example.
- Use TCP probes on a named port unless upstream documents an HTTP health path.
- Defaults are a single replica, a `ClusterIP` Service and no ingress.
- `values.schema.json` must cover every new or changed value, and new objects are closed
  (`additionalProperties: false`). `charts/mcp-server/values.schema.json` is the source,
  product charts hold identical copies and the library has none. The schema closes its root
  and the objects the chart defines. Objects that hold Kubernetes' or the user's own keys, such as `env`,
  `resources` and the probe handlers, stay open. Its root also allows `global` and `enabled`,
  so the chart works as a dependency, and `mcp-common`, where Helm puts the library's values.
- Name chart-specific scripts and workflows by chart, never generically.
- The full scaffold for a new chart is in [CONTRIBUTING.md](CONTRIBUTING.md).

## 5. Testing

- Every behaviour change ships a positive test and a negative test.
- Library behaviour is tested in `mcp-server`, which exposes every value and both modes. The
  library has no `tests/` or `ci/`, because it cannot render alone.
- `mcp-server` has one helm-unittest suite per template, at
  `charts/mcp-server/tests/<template>_test.yaml`, and more: `deployment_defaults_test.yaml`,
  for shipped defaults that other suites override suite-wide, `extra_ports_test.yaml`, for
  `extraPorts` across the Deployment and Service, `values_schema_test.yaml`, for the closed
  schema, `common_labels_test.yaml`, for `commonLabels` on every object, and
  `preset_<name>_test.yaml`, one per preset. `helm-test_test.yaml` covers the `helm test` pod,
  and `make test-mcp-check` runs the script it embeds, `files/mcp-check.js`.
- A product chart has three suites in `tests/`: `defaults_test.yaml`, for what its values
  render; `values_schema_test.yaml`, for rejected and accepted values, credentials through a
  Secret and `mode: supergateway` without a command; and `wrappers_test.yaml`, which turns on
  every optional object and checks that each template renders. `make test-product-chart-values`
  checks the same charts with the real `helm` binary.
- For new and changed tests, negative cases use `failedTemplate`: one for each `required`
  or `fail` path and one for each schema rejection. `mcp-server`'s suites use it.
- `mcp-server` has two modes, supergateway and native. They are separate output paths; test both.
- A script change gets a case under `scripts/tests/`.
- Test credentials are obvious dummies, never real or token-shaped values.

## 6. Versions and changelog

- Any change under `charts/<name>/` bumps that chart's `version` in `Chart.yaml` (SemVer),
  because `ct lint` enforces the increment. Never reuse a version.
- A change to `mcp-common` bumps the library and every chart built on it, in one PR: raise the
  library's version, set each chart's pin to it, run `helm dependency update charts/<chart>`,
  raise that chart's version and add its release notes. Helm refuses a stale pin. A change to
  `charts/mcp-server/values.yaml` is a library change.
- A change to a file that product charts copy from `mcp-server` bumps each product chart. An
  image change in `github-mcp`, `perses-mcp` or `toolbox-mcp` regenerates a preset, so
  `mcp-server` takes a bump too.
- A new version needs `docs/releases/<name>-<version>.md`, written for users: highlights,
  upgrade steps and breaking changes. It becomes the GitHub release's text.
- Rewrite `artifacthub.io/changes` for that version only. Use the structured `kind` and
  `description` form already in each `Chart.yaml`. The kinds are `added`, `changed`,
  `deprecated`, `removed`, `fixed` and `security`.
- `appVersion` tracks the default image and changes only when the image does. For `mcp-server`
  it is the supergateway version in the default image tag; for a product chart, the server
  image's tag before `@`, or the `X.Y.Z` of an `X.Y.Z-r<N>` tag, as this repository's own images
  have. The library has none.
- To move a pinned image to a newer tag, run
  `bash scripts/update-chart-image.sh <repository> <tag> <digest>`: it writes the versions,
  locks, changelogs, release notes and generated files for every chart that uses the image,
  and refuses a new major version. Check each line it prints, which names an old version or cites
  the image as its source.
- Where an upstream rebuilds a version tag and also publishes each build under a dated tag,
  `X.Y.Z-<yyyy-mm-dd>`, pin the dated one. The update scripts then offer the first build of a
  higher `X.Y.Z`, not a later build of the same version.
- Set `artifacthub.io/containsSecurityUpdates: "true"` only on a version that fixes a
  security issue, and remove it in the next version unless that one is also a security fix.

## 7. Images and upstream facts

- Use official images: the upstream project's own image or Docker's `mcp/` namespace. The one
  other kind allowed is this repository's own repackaging of an official image under `images/`,
  which copies the upstream build by digest, never patches or forks it, and is published under
  its own name and as unofficial. A chart pins such an image by its `X.Y.Z-r<N>` tag and
  digest. [images/README.md](images/README.md) has the maintenance steps.
- Never guess or fabricate a tag, digest, URL, version, environment variable or flag. Verify
  it from the registry and the upstream repository, and record the source.
- If a fact cannot be verified, stop and say so.
- An exception to the weekly image scan goes in `.github/image-scan-exceptions.yaml`, for the one
  `<repository>:<tag>` it was reviewed for.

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
- `add-chart`: when the maintainer asks for a new product chart. It runs `verify-upstream`.
- `release-chart`: to bump a chart version, or the library and every chart on it, write
  `artifacthub.io/changes` and hand off.

Edit the files under `.agents/skills/`. Never replace a link with a copy of the skill.
