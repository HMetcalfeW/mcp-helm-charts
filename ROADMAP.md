# Roadmap

One hardened chart that runs any MCP server and proves the install with a real MCP request. Not a catalogue of per-server charts.

## Next

In order:

1. Platform settings: `priorityClassName`, `topologySpreadConstraints`, `image.digest`, `service.appProtocol` for gateway discovery, and an opt-in NetworkPolicy.
2. `helm test` for the 2026-07-28 MCP revision, which removes `initialize`, while still testing older servers.
3. Charts published as signed OCI artifacts, with automatic pull requests for image updates.
4. One maintained example for the GitHub MCP server.

## Later, if users ask

- HTTPRoute
- PodDisruptionBudget
- Autoscaling for stateless servers
- More server examples

## Not planned

- A chart per MCP server
- OAuth or an auth proxy inside the chart
- Gateway-specific resource types

Send requests through the [issue forms](https://github.com/HMetcalfeW/mcp-helm-charts/issues/new/choose).
