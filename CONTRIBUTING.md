# Contributing

Thank you for your interest in contributing to MCP Helm Charts.

## Continuous integration

Every pull request, and every push to `main`, runs [`lint-test.yaml`](.github/workflows/lint-test.yaml): `make ci` and Trivy scans. On a pull request it also runs chart-testing lint and an install into kind for each changed chart; on a push to `main`, chart-testing compares `main` with itself, finds no changed chart and skips both. Its `ci-ok` job passes only when every other job succeeded. `main` requires that check and a branch that is up to date with `main`.

## Publishing

A merge to `main` publishes nothing. The maintainer starts the **Release Charts** workflow by hand from `main` (the Actions tab, or `gh workflow run release.yaml --ref main`). It runs the full test suite first, installing every chart, and then publishes new chart versions with [chart-releaser-action](https://github.com/helm/chart-releaser-action). The publishing job uses the `release` environment, so it waits for the maintainer's approval. Releases are on hold for now. The Helm repository is hosted on GitHub Pages:

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm search repo mcp-helm-charts
```

## Adding a new chart

### 1. Scaffold the chart directory

```
charts/<chart-name>/
├── Chart.yaml
├── README.md
├── values.yaml
├── values.schema.json
├── .helmignore
├── ci/
│   └── install-values.yaml      # values for ct install (kind, no real creds)
├── templates/
│   ├── _helpers.tpl
│   ├── deployment.yaml
│   ├── service.yaml
│   ├── secret.yaml
│   ├── configmap.yaml
│   ├── serviceaccount.yaml
│   └── NOTES.txt
└── tests/                       # helm-unittest suites
    ├── deployment_test.yaml
    ├── service_test.yaml
    ├── secret_test.yaml
    ├── configmap_test.yaml
    ├── serviceaccount_test.yaml
    └── notes_test.yaml
```

Use an existing chart (e.g., `charts/mcp-server/`) as a reference.

Also add the new chart to the `chart` dropdown in `.github/ISSUE_TEMPLATE/bug_report.yml`.

### 2. Chart conventions

- **Security first** — `runAsNonRoot`, drop all capabilities, `readOnlyRootFilesystem` with explicit `emptyDir` mounts where writes are needed.
- **Secrets via Kubernetes Secret** — credentials are never stored in ConfigMaps. Support both inline values and `existingSecret`.
- **TCP probes** — most MCP servers don't expose HTTP health endpoints. Use `tcpSocket` probes on a named port.
- **Configurable transport** — support SSE and Streamable HTTP where the upstream image allows it.
- **Minimal defaults** — single replica, `ClusterIP` service, no ingress by default.
- **Official images only** — use the upstream project's own image or Docker's `mcp/` namespace (e.g., `mcp/<chart-name>`). Do not fabricate version pins from unrelated sources.

### 3. Testing requirements

Every chart must have:

| Layer | Tool | What it covers |
|-------|------|----------------|
| Lint | `helm lint`, `shellcheck` | Template syntax, script correctness |
| Unit | `helm-unittest` | Template rendering for all value combinations |
| Install | `ct install` with `ci/install-values.yaml` | Deploys into kind with no real credentials |

Run locally:

```bash
make ci                            # Lint + helm-unittest + helm test script tests + skill and preset checks (the gate); needs node
make lint                          # Helm lint + shellcheck
make test CHART=<chart-name>       # Unit tests
make kind-test CHART=<chart-name>  # Install into kind
```

### 4. Naming conventions

This repo will hold many charts. Chart-specific scripts and CI workflows must be **chart-scoped**: put the chart name in the file name, so it's clear what each file belongs to.

### 5. Pull request checklist

See the [PR template](.github/PULL_REQUEST_TEMPLATE.md) for the full checklist. At minimum:

- `make ci` passes
- Chart version bumped in `Chart.yaml` (if a chart changed)
- `artifacthub.io/changes` rewritten for the new version (see [Changelog](#changelog))
- `values.schema.json` covers all values
- Unit tests cover all templates

## Changelog

There is no `CHANGELOG.md`. Each chart version's `artifacthub.io/changes` annotation in `Chart.yaml` lists the changes of that version only, and Artifact Hub builds the changelog from it. When you bump a chart's `version`, rewrite the annotation for the new version instead of appending to the old one.

Each entry has a `kind` and a `description`. The kinds are `added`, `changed`, `deprecated`, `removed`, `fixed` and `security`.

```yaml
annotations:
  artifacthub.io/changes: |
    - kind: added
      description: Support for the extraPorts value
    - kind: fixed
      description: Probe settings no longer conflict when the parent chart overrides the handler type
```

Set `artifacthub.io/containsSecurityUpdates: "true"` only on the version that contains a security fix. Remove it on the next version unless that version is also a security fix.

## Working with AI agents

[`AGENTS.md`](AGENTS.md) is the contract for agents and people alike: the commands to run and the chart rules. Its section 9 says which git rules apply to you. AI-assisted pull requests meet the same checklist as any other, and the contributor answers for every line they submit.

Agent skills live in `.agents/skills/` (Codex reads them there) and are linked into `.claude/skills/` (Claude Code reads them there) with relative symlinks. Edit the files under `.agents/skills/`, and run `make check-skills` after any change; it checks the skill format and the links, and needs `ruby`.

On Windows, a checkout needs symbolic links enabled. With `core.symlinks` set to `false`, Git checks symbolic links out as small plain files that contain the link text, so Claude Code sees no skills (Codex is unaffected). Never commit a link in that text-file form. If your system supports symbolic links, clone with `git clone -c core.symlinks=true <url>`, which sets the option before files are checked out; Git's documentation for [`core.symlinks`](https://git-scm.com/docs/git-config) says the setting defaults to `true` unless `git clone` or `git init` probes the filesystem and sets it to `false`. Whether Windows allows your account to create symbolic links is a setting of Windows, not of Git, so check Git for Windows' own documentation for it.

Skill files under `.agents/skills/` must use LF line endings, because the Ruby validator behind `make check-skills` rejects carriage returns in any skill file, and `.gitattributes` enforces LF on checkout, so `core.autocrlf=true` on Windows does not break them.

## Development prerequisites

- [Helm](https://helm.sh/docs/intro/install/) v3.17+
- [helm-unittest](https://github.com/helm-unittest/helm-unittest) plugin
- [shellcheck](https://www.shellcheck.net/)
- [Node.js](https://nodejs.org/) 18 or newer, for `make test-mcp-check`, which `make ci` runs
- [Ruby](https://www.ruby-lang.org/) (ships with macOS; `apt install ruby` on Debian and Ubuntu), for `make check-skills` and `make check-presets`
- [kind](https://kind.sigs.k8s.io/) (for install tests)
- [chart-testing (ct)](https://github.com/helm/chart-testing) with [yamllint](https://github.com/adrienverge/yamllint) and [Yamale](https://github.com/23andMe/Yamale), for `make ct-lint` (run it for any change under `charts/`; CI runs it too)

## Code of Conduct

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md). By taking part you agree to uphold it.

## Security

Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md). Do not open a public issue.
