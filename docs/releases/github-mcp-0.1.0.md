The first release of `github-mcp`, a chart of its own for the
[GitHub MCP server](https://github.com/github/github-mcp-server) v2.4.2, served over HTTP.

## Highlights

- Installs with no values: GitHub's own image, pinned by digest, on port 8082, path `/`.
- The cluster holds no GitHub token. Each client sends its own as `Authorization: Bearer <token>`.
- `helm test` checks that a request without a token is answered 401. It does not use a token or call a tool.
- The tools that write are on by default. For a read-only server, set `env.GITHUB_READ_ONLY` to `"true"`.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install github-mcp mcp-helm-charts/github-mcp --version 0.1.0 --wait
```

The chart adds no authentication of its own and serves plain HTTP. Put TLS in front of it before you expose it
outside the cluster.

## Upgrading

This is the first release, so there is nothing to upgrade and there are no breaking changes.

The defaults are those of `mcp-server`'s `github` preset. To move from it, install this chart as a new
release, point your clients at the new Service, then uninstall the old release: `helm upgrade` cannot turn
one chart into the other. The preset stays available.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/github-mcp-0.1.0/README.md#verify-a-chart-release).

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/github-mcp-0.1.0/charts/github-mcp/README.md)
