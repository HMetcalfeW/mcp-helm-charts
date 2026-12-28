# Contributing

Fork the repository, branch, and open a pull request from your fork. [`AGENTS.md`](AGENTS.md) holds the commands, chart rules, testing and versioning rules for people and AI agents alike; section 9 says which git rules apply to you. You answer for every line you submit, AI-assisted or not.

## Prerequisites

- [Helm](https://helm.sh/docs/intro/install/) v3.17+ and the [helm-unittest](https://github.com/helm-unittest/helm-unittest) plugin
- [shellcheck](https://www.shellcheck.net/), [jq](https://jqlang.org/) and [Node.js](https://nodejs.org/) 18 or newer
- [Ruby](https://www.ruby-lang.org/) (ships with macOS; `apt install ruby` on Debian and Ubuntu)
- [GnuPG](https://gnupg.org/), for the Helm provenance tests
- [kind](https://kind.sigs.k8s.io/), for install tests
- Docker, for `make test-hardened-image` and `make test-hardened-image-rejections`
- [chart-testing (ct)](https://github.com/helm/chart-testing) with [yamllint](https://github.com/adrienverge/yamllint) and [Yamale](https://github.com/23andMe/Yamale), for `make ct-lint`

## Checks

```bash
make ci                            # the local gate
make test CHART=<chart-name>       # unit tests for one chart
make sync-shared-chart-files       # after editing a file that other files are copied from
make ct-lint                       # chart-testing lint; run it for any change under charts/
make kind-test CHART=<chart-name>  # install into kind
make test-hardened-image IMAGE=<name>  # build and test an image under images/
make test-hardened-image-rejections    # after a change to the image test
```

Pull requests run [`lint-test.yaml`](.github/workflows/lint-test.yaml): `make ci` on Helm 3 and 4, Trivy scans, chart-testing lint and a kind install for each changed application chart, and, on Helm 3 and 4, an install of every `ci/*-values.yaml` in a `restricted` namespace and an upgrade from the newest published chart. A pull request that touches the images under `images/`, their scripts and tests, `mcp-check.js`, `mock-mcp-server.js`, `print-mcp-tools.js` or `lint-test.yaml` also builds, tests and Trivy-scans each image on amd64 and arm64, and rehearses the publish against a local registry. That scan warns about a critical vulnerability with a fix and blocks nothing. A change to an image needs a new tag; see [`images/README.md`](images/README.md). `main` requires its `ci-ok` job and an up-to-date branch.

## Adding a new chart

A new chart is a product chart: one MCP server, as values, tests and docs on the [`mcp-common`](charts/mcp-common/README.md) library. It has no template of its own. It needs an image that section 7 of [`AGENTS.md`](AGENTS.md) allows, with a version tag, that serves HTTP.

### 1. Scaffold the chart directory

```
charts/<name>-mcp/
├── Chart.yaml                # depends on mcp-common, with import-values: [defaults]
├── Chart.lock                # written by helm dependency update
├── README.md
├── values.yaml               # only what differs from the library's defaults
├── values.schema.json        # written by make sync-shared-chart-files
├── .helmignore               # written by make sync-shared-chart-files
├── templates/                # written by make sync-shared-chart-files
├── files/                    # written by make sync-shared-chart-files
├── ci/
│   └── install-values.yaml   # values for the kind installs, with no real credentials
└── tests/
    ├── defaults_test.yaml
    ├── values_schema_test.yaml
    └── wrappers_test.yaml
docs/releases/<name>-mcp-0.1.0.md
```

Write `Chart.yaml` and `values.yaml`, then run:

```bash
helm dependency update charts/<name>-mcp
make sync-shared-chart-files
```

Register the chart: add it to the table in [`README.md`](README.md), with a vulnerability badge like the other rows'; to the lists of charts in [`ROADMAP.md`](ROADMAP.md), section 1 of [`AGENTS.md`](AGENTS.md) and [`charts/mcp-common/README.md`](charts/mcp-common/README.md); to the `chart` dropdown in `.github/ISSUE_TEMPLATE/bug_report.yml`; and to `.github/CODEOWNERS`. Follow sections 3 (layout), 4 (chart rules), 5 (testing) and 7 (images) of [`AGENTS.md`](AGENTS.md), and complete the [PR template](.github/PULL_REQUEST_TEMPLATE.md) checklist. The [`add-chart` skill](.agents/skills/add-chart/SKILL.md) has the same steps in detail.

## Changelog

There is no `CHANGELOG.md`. Each version's `artifacthub.io/changes` annotation in `Chart.yaml` lists the changes of that version only, and Artifact Hub builds the changelog from it. When you bump `version`, rewrite the annotation instead of appending to it.

Each entry has a `kind` (`added`, `changed`, `deprecated`, `removed`, `fixed` or `security`) and a `description`:

```yaml
annotations:
  artifacthub.io/changes: |
    - kind: added
      description: Support for the extraPorts value
```

Set `artifacthub.io/containsSecurityUpdates: "true"` only on a version that contains a security fix, and remove it on the next one unless that is also a security fix.

Every version, a chart's first included, also needs release notes in `docs/releases/<chart-name>-<version>.md`, which become the text of its GitHub release: highlights, upgrade steps and breaking changes, written for users. `make check-release-notes` fails without them, or above 125000 bytes. The folder is outside the chart, so editing notes needs no version bump. To change the notes of a published release, merge the edit and run `gh release edit <chart-name>-<version> --notes-file docs/releases/<chart-name>-<version>.md`. Delete any draft release with the same tag first: `gh release edit` can change the draft instead.

## Publishing

A merge to `main` that raises a chart version starts the **Release Charts** workflow. The run
summary lists each version, its release notes and a diff since the last release. After the full
test suite passes, `sign-helm` waits for maintainer approval in the `release` environment. It
signs new archives, verifies each archive and its `.prov` file, and uploads the pairs as a run
artifact. See [Helm signing key setup](SECURITY.md#helm-provenance-setup).

The `release` job passes the verified pairs to [chart-releaser-action](https://github.com/helm/chart-releaser-action)
to publish to GitHub Releases and index them on GitHub Pages. It then checks the published files
and sets the release notes. The `sign-oci` job checks the chart against the published index and
the source on `main`, pushes the same chart and provenance to `oci://ghcr.io/<owner>/charts`,
and signs the OCI manifest with keyless Cosign.

The `verify` job runs [`published-charts-check.yaml`](.github/workflows/published-charts-check.yaml):
it compares one version of each chart that the public Helm repository serves with its release tag,
the one just published or else the newest stable one, installs the application charts among them on
kind with Helm 3 and 4 and runs `helm test`. The same check runs daily on the newest stable versions
and keeps an issue open while it fails. Other versions are not compared.

**A new chart's first release needs one more step.** GitHub makes a newly published package
[private by default](https://docs.github.com/en/packages/learn-github-packages/configuring-a-packages-access-control-and-visibility),
even one linked to this repository, so users cannot `helm pull` it from `oci://`. Once, after that
release, the maintainer opens the new package's settings on GitHub and changes its visibility to
public, which cannot be undone. Then check that a pull without any sign-in works:

```bash
anon="$(mktemp -d)"
# The placeholder entry keeps Helm from using a login saved in your system's credential store.
printf '{"auths":{"example.invalid":{}}}\n' > "$anon/config.json"
DOCKER_CONFIG="$anon" helm pull oci://ghcr.io/<owner>/charts/<chart-name> --version <version> \
  --registry-config "$anon/config.json" --destination "$anon"
```

When two runs wait for approval, the maintainer rejects the older and approves the newer. The
workflow refuses a version lower than one already published, ignoring prerelease parts.
For a transient failure, re-run the failed jobs within 30 days. If the approved artifact has expired,
the workflow changed, or a fix was required, start a new run with `gh workflow run release.yaml --ref main`
while `main` still has the version to publish. For an incomplete or invalid GitHub release, see
[release recovery](SECURITY.md#release-recovery).

If the version is already indexed, manually starting the workflow runs `sign-oci` without
Helm signing approval. Use `gh release edit` above to update the release notes in that case.

## Agent skills

Skills live in `.agents/skills/` and are linked into `.claude/skills/` with relative symlinks. Edit the files under `.agents/skills/`, with LF line endings, then run `make check-skills`.

On Windows, clone with `git clone -c core.symlinks=true <url>` from an account allowed to create symbolic links; otherwise the links check out as plain text files and Claude Code sees no skills. Never commit a link in that form.

## Conduct and security

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md). Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).
