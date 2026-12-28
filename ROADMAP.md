# Roadmap

A catalogue of Helm charts for MCP servers: a chart per server, built on the `mcp-common` library, and `mcp-server` for any other server. Each installable chart has a `helm test` that makes an MCP request to the running server.

## Charts

- `mcp-server`: any stdio command or HTTP image
- `argocd-mcp`, `atlassian-mcp`, `clickhouse-mcp`, `github-mcp`, `mongodb-mcp`, `neo4j-mcp`, `perses-mcp`, `toolbox-mcp`
- `mcp-common`: the library, not installable

## Next

- Hardened [images](images/README.md) of `mcp-atlassian` and of the `helm test` pod's Node.js, and charts that use them.
- After those, hardened images of supergateway and `github-mcp-server`, if the upkeep is manageable. Perses and Toolbox stay on upstream's images.
- More server charts, each from the vendor's or upstream project's own image, after its facts are verified.
- Removing the `mcp-server` presets, which repeat the values of `github-mcp`, `perses-mcp` and `toolbox-mcp`, in a release of its own.
- Server images that speak only stdio. A way to run them has been researched but not proven on Linux, so this is not promised.

## Later, if users ask

- An `MCPServer`, once the SIG Apps operator releases `v1`
- Metrics, once supergateway has them

## Not planned

- Ingress
- OAuth or an auth proxy inside a chart
- Gateway-specific resource types

Send requests through the [issue forms](https://github.com/HMetcalfeW/mcp-helm-charts/issues/new/choose).
