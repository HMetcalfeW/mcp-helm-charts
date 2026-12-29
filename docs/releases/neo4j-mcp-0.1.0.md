The first release of `neo4j-mcp`, a chart of its own for the
[Neo4j MCP server](https://github.com/neo4j/mcp) v2.2.0, served over HTTP.

**The default allowed hosts, `*.databases.neo4j.io`, let a caller name any Neo4j Aura database.** Set
`env.NEO4J_MCP_HTTP_ALLOWED_URIS` to your own database's host.

## Highlights

- Neo4j's own image, pinned by digest, on port 8000, path `/db/<database>/mcp`.
- The cluster holds no Neo4j credential. Each client sends its login in `Authorization` and the database's
  address in `X-Neo4j-MCP-URI`, on every request.
- Read-only mode on and telemetry off. The database needs the APOC plugin.
- `helm test` checks that a request without a login is answered 401. It reaches no database.
- The server is licensed under GPL-3.0; the chart is Apache-2.0.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install neo4j-mcp mcp-helm-charts/neo4j-mcp --version 0.1.0 --wait
```

Logins cross the network over plain HTTP. Put TLS in front of the server before you expose it outside the
cluster.

## Upgrading

This is the first release, so there is nothing to upgrade and there are no breaking changes.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/neo4j-mcp-0.1.0/README.md#verify-a-chart-release).

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/neo4j-mcp-0.1.0/charts/neo4j-mcp/README.md)
