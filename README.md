# MCP Helm Charts

[![Artifact Hub](https://img.shields.io/endpoint?url=https://artifacthub.io/badge/repository/mcp-helm-charts)](https://artifacthub.io/packages/search?repo=mcp-helm-charts)

Helm charts for deploying [Model Context Protocol](https://modelcontextprotocol.io/) (MCP) servers on Kubernetes.

The chart adds no login of its own, so anything that can reach the Service can use the tools, unless a native server does its own authentication or you give supergateway an API key. See [No authentication](charts/mcp-server/README.md#no-authentication).

## Available Charts

| Chart | Description | Mode |
|-------|-------------|------|
| [mcp-server](charts/mcp-server/) | Generic chart for any MCP server | Supergateway (stdio) or Native (HTTP) |

See [ROADMAP.md](ROADMAP.md) for upcoming charts.

## The `atlassian` chart was removed

Do not use its versions 0.1.0 to 0.1.2. Their `mcp/atlassian:latest` image lacks the v0.22.0 fixes, so anyone reaching the server can use your account with no login ([GHSA-vc8m-84rp-53hx](https://github.com/sooperset/mcp-atlassian/security/advisories/GHSA-vc8m-84rp-53hx)) or a made-up token ([GHSA-wrhw-j3f9-8vc6](https://github.com/sooperset/mcp-atlassian/security/advisories/GHSA-wrhw-j3f9-8vc6)).

If you installed it, uninstall it with `helm uninstall <release> -n <namespace>`. A Secret you created yourself (`existingSecret`) stays after the uninstall, so delete it too. Rotate the API token if untrusted workloads could reach the Service.

The generic `mcp-server` chart replaces per-server charts; see its [README](charts/mcp-server/README.md).

## Quick Start

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
```

The charts are also listed on [Artifact Hub](https://artifacthub.io/packages/search?repo=mcp-helm-charts).

### Deploy a stdio MCP server (supergateway mode)

Wraps any stdio-based MCP server and exposes it over Streamable HTTP. From chart 0.4.0, setting `command` is enough; see the [chart README](charts/mcp-server/README.md#install).

```bash
helm install aws-docs mcp-helm-charts/mcp-server \
  --set command="uvx awslabs.aws-documentation-mcp-server@latest"
helm test aws-docs   # once the pod is Ready: fails unless the server lists a tool
```

### Deploy a native HTTP MCP server

For servers that speak HTTP directly (FastMCP, Go SDK, etc.):

```yaml
# native-values.yaml
mode: native
image:
  repository: registry.example.com/my-mcp-server
  tag: "1.0.0"
nativeCommand:
  - python
  - -m
nativeArgs:
  - my_mcp_server
  - --host
  - "0.0.0.0"
  - --port
  - "8000"
# For a server with no HTTP /health path, probe the TCP port instead.
startupProbe:
  tcpSocket:
    port: http
livenessProbe:
  tcpSocket:
    port: http
readinessProbe:
  tcpSocket:
    port: http
```

```bash
helm install my-server mcp-helm-charts/mcp-server -f native-values.yaml
```

Replace the image, command and arguments with your server's own. The server must listen on `0.0.0.0` and on `server.port`. The readiness probe requests `/health` by default; the TCP probes above are for a server with no such path. See the [chart README](charts/mcp-server/README.md#native-mode).

A native server that serves more than one MCP endpoint from one process, one per port, adds the extra ports with `extraPorts`. Each entry becomes a named container port and a Service port targeting it, so a gateway can register each endpoint as its own upstream. Probes stay on `server.port`.

```yaml
extraPorts:
  - name: second
    containerPort: 8001
```

## Chart Conventions

All charts in this repo follow a consistent structure:

- **Security first** — non-root, drop all capabilities, read-only root filesystem
- **Health probes** — TCP for startup and liveness, HTTP `GET /health` for readiness; each can be replaced
- **Secrets via k8s Secret** — credentials are never baked into ConfigMaps
- **Configurable transport** — Streamable HTTP or SSE where supported
- **Minimal footprint** — single replica, ClusterIP service, no ingress by default

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for chart conventions, testing requirements, and how to add a new chart.

Check the [ROADMAP.md](ROADMAP.md) for charts we're looking for.

## Development

```bash
# Lint all charts
make lint

# Render templates for a chart
make template CHART=mcp-server

# Run integration tests (requires kind)
make kind-test CHART=mcp-server
```

## License

[Apache 2.0](LICENSE)
