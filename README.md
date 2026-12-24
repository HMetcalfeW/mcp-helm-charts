# MCP Helm Charts

[![Artifact Hub](https://img.shields.io/endpoint?url=https://artifacthub.io/badge/repository/mcp-helm-charts)](https://artifacthub.io/packages/search?repo=mcp-helm-charts)

One Helm chart, `mcp-server`, that runs a stdio or HTTP [Model Context Protocol](https://modelcontextprotocol.io/) (MCP) server on Kubernetes.

## Quick start

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install fetch mcp-helm-charts/mcp-server --set command="uvx mcp-server-fetch" --wait
helm test fetch
kubectl port-forward svc/fetch-mcp-server 8000:8000
```

Point your MCP client at `http://localhost:8000/mcp`. For Claude Code, run this in another terminal, because `port-forward` keeps running:

```bash
claude mcp add --transport http fetch http://localhost:8000/mcp
```

## Native HTTP server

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

The server must listen on `0.0.0.0` and on `server.port` (default `8000`).

## What you get

- A pod that runs as non-root with a read-only root filesystem, no capabilities and no API token.
- In supergateway (stdio) mode, a readiness check that starts your server and pings it.
- A `helm test` that makes a real MCP request, `tools/list`, to servers of MCP 2026-07-28 and older.
- A misspelled chart value, such as `server.statefull`, fails the install.
- A default image pinned by digest.
- Autoscaling, a PodDisruptionBudget, a Gateway API `HTTPRoute`, a NetworkPolicy and persistent storage, all off by default.
- [Presets](charts/mcp-server/README.md#presets) that run the GitHub, Perses and MCP Toolbox servers.

> [!WARNING]
> The chart adds no authentication: by default, anything that can reach the Service can call your server's tools. See [No authentication](charts/mcp-server/README.md#no-authentication).

## Verify a chart release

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

To verify another version, use that version's OCI manifest digest, including the `sha256:` prefix.

### Helm provenance

For a release that includes a `.tgz.prov` asset, save its armored public key as `helm.asc` and get
the expected full primary fingerprint through an independent trusted channel. Check that the
entire file is a single `PGP PUBLIC KEY BLOCK`, then inspect the keys it contains.

```bash
gpg --show-keys --fingerprint helm.asc
```

Proceed only if GnuPG succeeds and reports exactly one `pub` entry, no secret keys, and a full
primary fingerprint that matches the expected value. Convert the checked file to a binary keyring
for Helm.

```bash
gpg --dearmor <helm.asc >helm-public.gpg
```

Set `version` to the signed chart version you want. Use the repository or OCI reference with
`--verify` and point Helm at the binary keyring.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm pull mcp-helm-charts/mcp-server --version "$version" --verify --keyring ./helm-public.gpg
helm install fetch mcp-helm-charts/mcp-server --version "$version" --verify --keyring ./helm-public.gpg \
  --set command="uvx mcp-server-fetch" --wait
```

```bash
oci=oci://ghcr.io/hmetcalfew/charts/mcp-server
helm pull "$oci" --version "$version" --verify --keyring ./helm-public.gpg
helm install fetch "$oci" --version "$version" --verify --keyring ./helm-public.gpg \
  --set command="uvx mcp-server-fetch" --wait
```

## Links

- [Chart README](charts/mcp-server/README.md): configuration, parameters and upgrading
- [Roadmap](ROADMAP.md)
- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)
- The `atlassian` chart was withdrawn; if you installed it, see [Withdrawn charts](SECURITY.md#withdrawn-charts).
- [Apache 2.0 license](LICENSE)
