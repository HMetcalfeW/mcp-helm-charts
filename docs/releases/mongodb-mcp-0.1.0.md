The first release of `mongodb-mcp`, a chart of its own for the
[MongoDB MCP server](https://github.com/mongodb-js/mongodb-mcp-server) 3.6.0, served over HTTP.

**The server asks clients for no login, and everyone who connects uses the one MongoDB account you
configure.** Upstream says not to run it as a shared, internet-facing endpoint without your own
authentication in front of it.

## Highlights

- MongoDB's own image, pinned by digest, on port 8000, path `/mcp`. The pin is the dated build
  `3.6.0-2026-12-28`, because `3.6.0` itself is rebuilt daily.
- Read-only mode on, telemetry off and the connect tools disabled.
- A NetworkPolicy admits only the release's namespace. It needs a network plugin that enforces it.
- Set `MDB_MCP_CONNECTION_STRING` through `existingSecret`. Without it the server lists tools but reaches no
  database.
- `helm test` checks that the server lists tools. It reaches no database.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install mongodb-mcp mcp-helm-charts/mongodb-mcp --version 0.1.0 --wait
```

## Upgrading

This is the first release, so there is nothing to upgrade and there are no breaking changes.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mongodb-mcp-0.1.0/README.md#verify-a-chart-release).

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mongodb-mcp-0.1.0/charts/mongodb-mcp/README.md)
