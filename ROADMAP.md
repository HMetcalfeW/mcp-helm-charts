# Roadmap

One hardened chart that runs any MCP server and proves the install with a real MCP request. Not a catalogue of per-server charts.

## Next

In order:

1. Charts published as signed OCI artifacts.
2. Automatic pull requests for image updates, a weekly image scan and a check of the published chart.

## Later, if users ask

- More presets
- An `MCPServer`, once the SIG Apps operator releases `v1`
- Metrics, once supergateway has them

## Not planned

- A chart per MCP server
- Ingress
- OAuth or an auth proxy inside the chart
- Gateway-specific resource types

Send requests through the [issue forms](https://github.com/HMetcalfeW/mcp-helm-charts/issues/new/choose).
