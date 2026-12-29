---
name: add-chart
description: "Add a new product chart, charts/<name>-mcp, for one MCP server on the mcp-common library chart. Use when the maintainer asks to add, create, scaffold or implement a chart for a named MCP server. Runs verify-upstream first, writes the thin values, Chart.yaml with the pinned dependency, README, release notes and three test suites, generates the shared files and wires the repository docs. Stops if the image cannot serve HTTP, has no version tag, or the maintainer did not ask for this chart."
license: Apache-2.0
compatibility: "Needs helm, helm-unittest, shellcheck and ruby on PATH, plus the network access verify-upstream needs (the image's registry, hub.docker.com, raw.githubusercontent.com, github.com). ct is optional. Works in Claude Code and Codex."
---

# add-chart

Create one product chart in `charts/<name>-mcp/` from verified upstream facts. Read
`AGENTS.md` first; it owns the commands, the chart rules and the git rules.

A product chart is values, tests and docs on the `mcp-common` library. It has no template of
its own: its `templates/` are copies of the one-line files in `charts/mcp-server`.

## Stop conditions

Check these before any file is written. Each is a stop: report it and ask.

- **The maintainer did not ask for this specific chart.** A roadmap entry is not a request.
- **The upstream is stdio-only**, meaning the image cannot serve HTTP at all. There is no
  product chart for such an image yet; `mcp-server` runs stdio servers as `npx` or `uvx`
  commands. An image that defaults to stdio but can serve HTTP when an environment variable
  or flag selects it is acceptable: the values must then set that transport explicitly.
- **The image has no version tag**, only `latest`: it cannot be pinned by version.
- **`verify-upstream` ends with a blocking `UNVERIFIED` fact** (image, tag, transport, port,
  credentials).
- **The server cannot reach Ready, or pass `helm test`, without real credentials.**
- **The chart needs a template or a value the library does not have.** That is a library
  change, and the maintainer decides it.
- A tool is missing: name it and its install command; do not work around it.

## Steps

1. **Check the stops above.** Work in a git worktree of its own.
2. **Run `verify-upstream`** for the image the server's vendor or upstream project publishes,
   or Docker's `mcp/` image. Carry its output block into the PR body, under "Upstream
   verification".
3. **`values.yaml`**: only what differs from `charts/mcp-server/values.yaml`, each taken from
   the `verify-upstream` block. Usually:
   - `mode: native`;
   - `image.repository`, and `image.tag` as `"<tag>@sha256:<digest>"`. When upstream rebuilds a
     version tag, pin the immutable dated tag `X.Y.Z-<yyyy-mm-dd>` if it publishes one, and say why
     in a comment: the update scripts follow it to the first build of a higher `X.Y.Z`;
   - `nativeArgs`, `server.port`, `server.path`, `service.port`;
   - `server.healthEndpoint`, only for a health path that upstream code defines at the
     verified commit (file and line recorded); the PR says a kind install must confirm it;
   - `env` for non-secret settings, and `helmTest.expect` (`tools` or `unauthorized`).

   No credential and no credential default. Start with a comment that says what the server is
   and what the user must set (URLs, Secret keys), with the source URLs, and end with a link
   to the full parameter list,
   `https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters`.
4. **`Chart.yaml`**: `apiVersion: v2`, `name: <name>-mcp`, `type: application`,
   `version: 0.1.0`, `appVersion` the image tag before `@` (the `X.Y.Z` of an `X.Y.Z-r<N>` tag), `home` and
   `sources` from the verified facts, `maintainers` as in `mcp-server`, and the dependency, with the version that
   `charts/mcp-common/Chart.yaml` has now:

   ```yaml
   dependencies:
     - name: mcp-common
       version: <library version>
       repository: file://../mcp-common
       import-values:
         - defaults
   ```

   Annotations as in `mcp-server`: `category`, `license`, `links`, `signKey` (copy it), then
   `artifacthub.io/images` with the server image and the `helm test` image (`helmTest.image`
   in `charts/mcp-server/values.yaml`), and `artifacthub.io/changes` with one
   `kind: added` entry.
5. **README** (`charts/<name>-mcp/README.md`): directly under the title, the vulnerability badge
   line, with the chart's name in place of `<name>-mcp`:

   ```markdown
   [![Vulnerabilities in the <name>-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/<name>-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/<name>-mcp.md)
   ```

   Then what it runs and whose image it is; install;
   credentials, with `existingSecret` shown first and no secret in any `--set` example; who
   can call the tools and with whose account; the server's egress destinations; what
   `helm test` proves; how to verify the signature; links to the image, the upstream
   repository and the full parameter list.
6. **Release notes**: `docs/releases/<name>-mcp-0.1.0.md`, written for users.
7. **Dependency**: `helm dependency update charts/<name>-mcp`. Commit the `Chart.lock` it
   writes, not the archive under `charts/<name>-mcp/charts/`.
8. **Shared files**: `make sync-shared-chart-files` writes `templates/`,
   `values.schema.json`, `files/mcp-check.js` and `.helmignore`. Never edit those by hand.
9. **Tests**, three suites in `tests/`, with obvious dummy credentials:
   - `defaults_test.yaml`: the pinned image, no command, arguments, container and Service
     port, probes, security context, `helm test` expectation and notes.
   - `values_schema_test.yaml`: `failedTemplate` for a misspelled root key, a misspelled
     nested key and a wrong type, and for `mode: supergateway` without a command; positives
     for a library value set flat, an `env` entry merged with the chart's own,
     `startupProbe: null` removing the probe, and credentials reaching the container only
     through `secrets` or `existingSecret`.
   - `wrappers_test.yaml`: turn on every optional object and assert that each template renders
     its kind.

   A suite that asserts on a template with a checksum annotation also lists the templates the
   checksum includes under `templates:` and sets `template:` per test. The notes are not YAML:
   assert on them with `matchRegexRaw`.
10. **`ci/install-values.yaml`**: what CI installs on kind, with no real credential. A comment
    is enough when the defaults install as they are.
11. **Repo wiring**: add the chart's row to the table in the root `README.md`, with its badge
    in the Vulnerabilities column as the other rows have it, its option to
    the `chart` dropdown in `.github/ISSUE_TEMPLATE/bug_report.yml` and its line to
    `.github/CODEOWNERS`; add it to the lists of charts in `ROADMAP.md` and `AGENTS.md`
    section 1.
12. **Verify**: `make ci`; `make ct-lint` if `ct` is installed. Do not run `make kind-test`
    unless the maintainer asked. Then hand off or open a draft PR per `AGENTS.md`. Agents
    never merge, tag or publish.

## What the library already does

Do not repeat these in a product chart, and do not override them to weaken them:

- UID and GID 10001, non-root, all capabilities dropped, read-only root filesystem, seccomp
  `RuntimeDefault`, no privilege escalation, no API token mounted.
- `/tmp` is the writable `emptyDir`. Point each path the server writes to under it through
  `env`, or add an `emptyDir` with `extraVolumes` and `extraVolumeMounts`.
- One replica, `ClusterIP`, no ingress; `NetworkPolicy`, `HTTPRoute`, autoscaling and storage
  are off.
- Startup and liveness probes check the TCP port; readiness uses the health path when
  `server.healthEndpoint` is set, and the port otherwise.
- Credentials come from `secrets` or `existingSecret`, never from the ConfigMap or args.

## Done when

- `make ci` passes with the new chart present.
- The PR body holds the `verify-upstream` block, and no secret appears anywhere.
- The handoff lists what was not run (`ct`, kind) and every `UNVERIFIED` fact.
- The PR flags for kind-install confirmation: that the image runs as UID 10001 on a read-only
  root filesystem, its writable paths, and any health path.
