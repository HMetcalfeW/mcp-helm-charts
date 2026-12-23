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

## Links

- [Chart README](charts/mcp-server/README.md): configuration, parameters and upgrading
- [Presets](charts/mcp-server/README.md#presets)
- [Roadmap](ROADMAP.md)
- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)
- The `atlassian` chart was withdrawn; if you installed it, see [Withdrawn charts](SECURITY.md#withdrawn-charts).
- [Apache 2.0 license](LICENSE)
