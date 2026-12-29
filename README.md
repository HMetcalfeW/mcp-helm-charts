![A container tug crosses a teal harbor at sunset as a striped lighthouse shines from the rocky shore.](docs/assets/harbor.svg)

# MCP Helm Charts

Run [Model Context Protocol](https://modelcontextprotocol.io/) (MCP) servers on Kubernetes with Helm.

[![Artifact Hub](https://img.shields.io/endpoint?url=https://artifacthub.io/badge/repository/mcp-helm-charts)](https://artifacthub.io/packages/search?repo=mcp-helm-charts)

[Quick start](#quick-start) · [`mcp-server` parameters](charts/mcp-server/README.md#parameters) · [Verify a release](#verify-a-chart-release)

## Charts

- **Developer tools** — [Argo CD](charts/argocd-mcp/README.md) · [GitHub](charts/github-mcp/README.md) · [Jira and Confluence](charts/atlassian-mcp/README.md) · [Perses](charts/perses-mcp/README.md)
- **Databases** — [ClickHouse](charts/clickhouse-mcp/README.md) · [MCP Toolbox](charts/toolbox-mcp/README.md) · [MongoDB](charts/mongodb-mcp/README.md) · [Neo4j](charts/neo4j-mcp/README.md)
- **Your own server with `mcp-server`** — [Run a stdio command](#quick-start) · [Deploy an HTTP image](#native-http-server)

<details>
<summary>Chart versions, default images and vulnerability reports</summary>

| Chart | Server | Image | Vulnerabilities | Version |
|-------|--------|-------|-----------------|---------|
| [`mcp-server`](charts/mcp-server/README.md) | Any: a stdio command run with `npx` or `uvx`, or your own HTTP image | `supercorp/supergateway` by default | [![Vulnerabilities in the mcp-server image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/mcp-server.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/mcp-server.md) | 0.9.0 |
| [`argocd-mcp`](charts/argocd-mcp/README.md) | [MCP server for Argo CD](https://github.com/argoproj-labs/mcp-for-argocd) | `ghcr.io/argoproj-labs/mcp-for-argocd:v0.9.1` | [![Vulnerabilities in the argocd-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/argocd-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/argocd-mcp.md) | 0.2.0 |
| [`atlassian-mcp`](charts/atlassian-mcp/README.md) | Jira and Confluence, through [mcp-atlassian](https://github.com/sooperset/mcp-atlassian), a community project | `ghcr.io/hmetcalfew/images/mcp-atlassian:0.25.2-r1` | [![Vulnerabilities in the atlassian-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/atlassian-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/atlassian-mcp.md) | 0.2.0 |
| [`clickhouse-mcp`](charts/clickhouse-mcp/README.md) | [ClickHouse MCP server](https://github.com/ClickHouse/mcp-clickhouse) | `ghcr.io/clickhouse/mcp-clickhouse:0.10.0` | [![Vulnerabilities in the clickhouse-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/clickhouse-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/clickhouse-mcp.md) | 0.2.0 |
| [`github-mcp`](charts/github-mcp/README.md) | [GitHub MCP server](https://github.com/github/github-mcp-server) | `ghcr.io/github/github-mcp-server:v2.4.2` | [![Vulnerabilities in the github-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/github-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/github-mcp.md) | 0.2.0 |
| [`mongodb-mcp`](charts/mongodb-mcp/README.md) | [MongoDB MCP server](https://github.com/mongodb-js/mongodb-mcp-server) | `mongodb/mongodb-mcp-server:3.6.0-2026-12-28` | [![Vulnerabilities in the mongodb-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/mongodb-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/mongodb-mcp.md) | 0.2.0 |
| [`neo4j-mcp`](charts/neo4j-mcp/README.md) | [Neo4j MCP server](https://github.com/neo4j/mcp) | `neo4j/mcp:v2.2.0` | [![Vulnerabilities in the neo4j-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/neo4j-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/neo4j-mcp.md) | 0.2.0 |
| [`perses-mcp`](charts/perses-mcp/README.md) | [Perses MCP server](https://github.com/perses/mcp-server) | `persesdev/mcp-server:v0.4.0` | [![Vulnerabilities in the perses-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/perses-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/perses-mcp.md) | 0.2.0 |
| [`toolbox-mcp`](charts/toolbox-mcp/README.md) | [MCP Toolbox](https://github.com/googleapis/mcp-toolbox) | `us-central1-docker.pkg.dev/database-toolbox/toolbox/toolbox:1.21.0` | [![Vulnerabilities in the toolbox-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/toolbox-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/toolbox-mcp.md) | 0.2.0 |
| [`mcp-common`](charts/mcp-common/README.md) | None: the library the others are built on. You cannot install it | none | none | 0.2.0 |

Each default image is pinned by version and digest.

The badges count critical and high findings in each chart's main image, with or without a fix. [Browse the weekly vulnerability reports](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/README.md).

</details>

## Quick start

> [!WARNING]
> No chart adds authentication of its own. By default, the servers in `argocd-mcp`, `atlassian-mcp`, `clickhouse-mcp`, `github-mcp` and `neo4j-mcp` require a client token or login.
>
> The servers in `mongodb-mcp`, `perses-mcp` and `toolbox-mcp` let anyone who can reach their Service call their tools without signing in.
>
> For `mcp-server`, client authentication depends on your server and settings. See [No authentication](charts/mcp-server/README.md#no-authentication).

### Add the Helm repository

Use Helm and `kubectl` with access to a Kubernetes cluster. Add this repository before running any of the install examples.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
```

### Run a stdio server

This example runs the Fetch server through supergateway. The pod needs network access to the package registry to fetch the server at startup.

```bash
helm install fetch mcp-helm-charts/mcp-server --set command="uvx mcp-server-fetch" --wait
helm test fetch
kubectl port-forward svc/fetch-mcp-server 8000:8000
```

Point your MCP client at `http://localhost:8000/mcp`. For Claude Code, keep the port forward running and enter the following in another terminal.

```bash
claude mcp add --transport http fetch http://localhost:8000/mcp
```

## Install a server's chart

The charts named after a server already set its image, arguments and port. [Add the Helm repository](#add-the-helm-repository), then install the GitHub server.

```bash
helm install github-mcp mcp-helm-charts/github-mcp --wait
helm test github-mcp
kubectl port-forward svc/github-mcp 8082:8082
```

Point your MCP client at `http://localhost:8082/` and configure it to send its own GitHub token in the `Authorization: Bearer` header. The cluster holds no GitHub token, and `helm test` checks that a request without one gets a 401 response.

For another server, follow its [install guide](#charts) to see what to set, such as the address of your instance or a Secret with credentials, and what `helm test` checks.

Every installable chart takes the same top-level values, such as `--set replicaCount=2` or `--set env.NAME=value`. The [`mcp-server` parameters](charts/mcp-server/README.md#parameters) list them all. `helm show values` on a server's chart prints only what that chart changes.

If one parent chart depends on two of these charts, pick versions built on the same `mcp-common` version. Run `helm show chart` and check `dependencies`. Helm template names are global, so otherwise one version's templates render both charts.

A parent chart can use a server's chart under an alias. Using two aliases for the same product chart requires Helm 4. On Helm 3 it fails with `nil pointer evaluating interface {}.create`.

## Native HTTP server

The chart [adds no authentication](charts/mcp-server/README.md#no-authentication). Anyone who can reach the Service can call its tools unless your server checks credentials.

[Add the Helm repository](#add-the-helm-repository) and save this example as `native-values.yaml`. Set your image repository and tag, then adjust the command and arguments as needed. The server must listen on `0.0.0.0` and on `server.port` (default `8000`).

```yaml
# native-values.yaml
mode: native
image:
  repository: registry.example.com/my-mcp-server
  tag: "1.0.0"
nativeCommand: ["python", "-m", "my_mcp_server"]
nativeArgs: ["--host", "0.0.0.0", "--port", "8000"]
server:
  healthEndpoint: /healthz # leave out if the server has no HTTP health path
```

```bash
helm install my-server mcp-helm-charts/mcp-server -f native-values.yaml
```

## What you get

- A pod that runs as non-root with a read-only root filesystem, no capabilities and no API token.
- In supergateway (stdio) mode, a readiness check that starts your server and pings it.
- With the default `helmTest.expect` of `tools`, `helm test` sends `tools/list` to servers that speak MCP 2026-07-28 or older and expects at least one tool. Set `helmTest.expect` to `unauthorized` to check that a request without a token or login returns HTTP 401. The product charts that require client authentication by default already use this setting.
- A misspelled chart value, such as `server.statefull`, fails the install.
- Autoscaling, a PodDisruptionBudget, a Gateway API `HTTPRoute` and persistent storage are off by default. Only `mongodb-mcp` enables a NetworkPolicy by default.
- In `mcp-server`, [presets](charts/mcp-server/README.md#presets) that run the GitHub, Perses and MCP Toolbox servers with the same values as their charts.

## Verify a chart release

### Helm provenance

`mcp-server` 0.7.1 is the first release with a Helm provenance signature. The release
workflow signs every chart version after it with the same key. The commands below
use Helm 3.17 or newer, GnuPG, `curl` and `shasum`. Confirm the full primary fingerprint below with
the maintainer through a separate channel you already trust before using this key.

`040BB94B48AA993F451C0CEEEFA226ABDA6D9D0D`

In a new working directory, download and inspect the release's public key.

```bash
mkdir -m 700 gnupg &&
  curl -fsSLo helm.asc \
    https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/163e5327a55051e5520771f7adedd4b8f4c873e6/keys/helm.asc &&
  gpg --no-options --batch --homedir "$PWD/gnupg" --show-keys --fingerprint helm.asc
```

Proceed only if GnuPG shows one `pub` entry, no secret keys and the full fingerprint you
confirmed immediately below `pub`. The checksum below checks that the file is the exact
reviewed export of this single public key before converting it to a binary keyring.

```bash
printf '%s  helm.asc\n' c138f853669f953a114f431936b93c83b1d7e13e103c881231c35e82c68e9d9f |
  shasum -a 256 -c - &&
  gpg --no-options --batch --homedir "$PWD/gnupg" --dearmor --output helm-public.gpg helm.asc
```

Choose a chart and version from the release details under [Charts](#charts).

```bash
chart=github-mcp
version=0.2.0
```

Choose either source below. Use `helm pull` to verify and download the chart, or `helm install`
to verify and install it. Helm fails if the signature is missing or verification fails.

**Helm repository**

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm pull "mcp-helm-charts/$chart" --version "$version" --verify --keyring ./helm-public.gpg
helm install "$chart" "mcp-helm-charts/$chart" --version "$version" --verify --keyring ./helm-public.gpg --wait
```

**OCI registry**

```bash
helm pull "oci://ghcr.io/hmetcalfew/charts/$chart" --version "$version" --verify --keyring ./helm-public.gpg
helm install "$chart" "oci://ghcr.io/hmetcalfew/charts/$chart" --version "$version" --verify --keyring ./helm-public.gpg --wait
```

Add the values from the chart's README to `helm install`. In the default stdio mode,
`mcp-server` needs a command such as `--set command="uvx mcp-server-fetch"`. Use
`helm pull` for the `mcp-common` library.

### Cosign verification for OCI

The `mcp-server` 0.7.0 release has a keyless signature on its OCI manifest and shipped without
a Helm `.tgz.prov` file. Verify the 0.7.0 manifest with Cosign v3.

```bash
digest=sha256:0a3d137d0d6fd5a6dfaf4c7feff408e83db3702e33ed5936374ae323314af5fc
cosign verify \
  --certificate-identity https://github.com/HMetcalfeW/mcp-helm-charts/.github/workflows/release.yaml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  "ghcr.io/hmetcalfew/charts/mcp-server@$digest"
```

To verify the Cosign signature of another chart or version, use its name and its OCI manifest
digest, including the `sha256:` prefix.

See [Helm provenance setup](SECURITY.md#helm-provenance-setup) for how release signing is configured.

## Hardened images

The [hardened images guide](images/README.md) explains how this repository builds, publishes and signs its unofficial repackaging of mcp-atlassian and its Node.js image for `helm test`. Both are built without a shell or package manager. `atlassian-mcp` runs the first, and the `helm test` pod of each installable chart runs the second.

## Links

- [Configure or upgrade `mcp-server`](charts/mcp-server/README.md)
- [Roadmap](ROADMAP.md)
- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)
- If you installed the withdrawn `atlassian` chart, see [Withdrawn charts](SECURITY.md#withdrawn-charts). `atlassian-mcp` is a separate chart.
- [Apache 2.0 license](LICENSE)
