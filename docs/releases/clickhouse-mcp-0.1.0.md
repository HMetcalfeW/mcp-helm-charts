The first release of `clickhouse-mcp`, a chart of its own for [ClickHouse's MCP server](https://github.com/ClickHouse/mcp-clickhouse) 0.10.0, served over HTTP.

## Highlights

- **The server does not start without a key of your own.** Clients send it as `Authorization: Bearer <key>`.
- Every call uses the one ClickHouse user you give it, so make it a dedicated, read-only one. Queries are read-only by default.
- The server answers only for host names on its list: the chart fills in the Service's own, and `EXTRA_ALLOWED_HOSTS` adds yours.

Create the Secret, then install. This writes a new key to a file, which you do not commit, without printing it:

```bash
(umask 077; printf 'CLICKHOUSE_MCP_AUTH_TOKEN=%s\n' "$(openssl rand -hex 32)" > credentials.env)
```

Add your ClickHouse user to `credentials.env` in an editor, as `CLICKHOUSE_USER=<user>` and `CLICKHOUSE_PASSWORD=<password>` lines, and then:

```bash
kubectl create secret generic clickhouse-mcp-credentials --from-env-file=credentials.env
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install clickhouse-mcp mcp-helm-charts/clickhouse-mcp --version 0.1.0 --wait \
  --set existingSecret=clickhouse-mcp-credentials --set env.CLICKHOUSE_HOST=clickhouse.example.com
```

Traffic is plain HTTP: do not expose the server outside the cluster without TLS in front of it.

## Upgrading

This is the first release, so there is nothing to upgrade and there are no breaking changes.

To check the signature before you install, follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/clickhouse-mcp-0.1.0/README.md#verify-a-chart-release).

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/clickhouse-mcp-0.1.0/charts/clickhouse-mcp/README.md)
