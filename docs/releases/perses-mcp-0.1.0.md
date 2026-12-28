The first release of `perses-mcp`, a chart of its own for the
[Perses MCP server](https://github.com/perses/mcp-server) v0.4.0.

## Highlights

- The Perses project's own image, pinned by digest, on port 8000, path `/mcp`.
- Read-only by default.
- `helm test` checks that the server lists tools. It does not check that your Perses server is reachable.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install perses-mcp mcp-helm-charts/perses-mcp --version 0.1.0 --wait \
  --set env.PERMCP_PERSES_SERVER_URL=https://perses.example.com
```

## Before you install

- **Set `env.PERMCP_PERSES_SERVER_URL`** to your Perses server. The install succeeds without it.
- **The server has no authentication.** Anyone who reaches the Service can call its tools, and with Perses
  credentials set, every client acts as that account.
- **If Perses needs a sign-in,** put `PERMCP_PERSES_SERVER_NATIVE_AUTH_LOGIN` and
  `PERMCP_PERSES_SERVER_NATIVE_AUTH_PASSWORD` in a Secret named in `existingSecret`. The chart README also has
  OAuth client credentials and a static token, which expires (15 minutes by default) and cannot be renewed.
  Set only one method: the server refuses to start with two.
- **Keep one replica:** sessions live in memory.

## Upgrading

This is the first release, so there is nothing to upgrade and there are no breaking changes.

The defaults are those of `mcp-server`'s `perses` preset. To move from it, install this chart as a new
release with your own values, point your clients at the new Service, then uninstall the old release:
`helm upgrade` cannot turn one chart into the other. The preset stays available.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/perses-mcp-0.1.0/README.md#verify-a-chart-release).

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/perses-mcp-0.1.0/charts/perses-mcp/README.md)
