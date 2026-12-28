The first release of `toolbox-mcp`, a chart of its own for
[MCP Toolbox](https://github.com/googleapis/mcp-toolbox) 1.21.0.

**With the defaults, anyone who can reach the Service can run any SQL on the database.** It is a scratch
SQLite database to try the server with: no credential, and no client authentication.

## Highlights

- Installs with no values: the project's own image, pinned by digest, on port 8000, path `/mcp`.
- Each pod has its own database in `/tmp`, lost when the pod goes. The chart README says how to change that.
- `helm test` checks that the server lists tools. It does not run SQL.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install toolbox-mcp mcp-helm-charts/toolbox-mcp --version 0.1.0 --wait
```

## Upgrading

This is the first release, so there is nothing to upgrade and there are no breaking changes.

The defaults are those of `mcp-server`'s `toolbox` preset. To move from it, install this chart as a new
release, point your clients at the new Service, then uninstall the old release: `helm upgrade` cannot turn
one chart into the other. The preset stays available.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/toolbox-mcp-0.1.0/README.md#verify-a-chart-release).

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/toolbox-mcp-0.1.0/charts/toolbox-mcp/README.md)
