# clickhouse-mcp

[![Vulnerabilities in the clickhouse-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/clickhouse-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/clickhouse-mcp.md)

Runs the [ClickHouse MCP server](https://github.com/ClickHouse/mcp-clickhouse) 0.10.0 over HTTP on Kubernetes, as a Deployment behind a `ClusterIP` Service. It runs ClickHouse's own image, `ghcr.io/clickhouse/mcp-clickhouse`, pinned by digest.

> [!WARNING]
> **Everyone with the server's key queries ClickHouse as the one user you give it.** Use a dedicated read-only ClickHouse user with the fewest rights, and do not expose the server outside the cluster without TLS in front of it.

## Install, test, connect

**The server does not start without a key of your own, `CLICKHOUSE_MCP_AUTH_TOKEN`, so create its Secret first.** An install without it never becomes Ready, and `kubectl logs deployment/clickhouse-mcp` shows `Authentication is required for HTTP/SSE transports`. This writes a new key to a file, which you do not commit, without printing it:

```bash
(umask 077; printf 'CLICKHOUSE_MCP_AUTH_TOKEN=%s\n' "$(openssl rand -hex 32)" > credentials.env)
```

Add your ClickHouse user to the file in an editor, as two more lines with no quotes around the values:

```text
CLICKHOUSE_USER=<user>
CLICKHOUSE_PASSWORD=<password>
```

```bash
kubectl create secret generic clickhouse-mcp-credentials --from-env-file=credentials.env
```

Name the Secret and your ClickHouse server in a values file:

```yaml
# clickhouse-values.yaml
existingSecret: clickhouse-mcp-credentials
env:
  CLICKHOUSE_HOST: clickhouse.example.com
```

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install clickhouse-mcp mcp-helm-charts/clickhouse-mcp -f clickhouse-values.yaml --wait
helm test clickhouse-mcp --logs
kubectl port-forward svc/clickhouse-mcp 8000:8000
```

Point your MCP client at `http://localhost:8000/mcp`, or at `http://clickhouse-mcp.<namespace>.svc.cluster.local:8000/mcp` inside the cluster, and set it to send an `Authorization: Bearer <key>` header, with the value of `CLICKHOUSE_MCP_AUTH_TOKEN`. These names are for a release called `clickhouse-mcp`; the install notes print them for any other.

## What to set

`env.CLICKHOUSE_HOST` is your ClickHouse server's host name. **The server checks it, and the user and password, on the first tool call, not at start**: a pod can be Ready and every call still fail.

Set these under `env` if your server differs from the defaults. [The server's README](https://github.com/ClickHouse/mcp-clickhouse/blob/c74bee9eb369dd90f446ef4e2222d5839e969850/README.md#L896-L926) describes them.

| Variable | Default | Use |
|----------|---------|-----|
| `CLICKHOUSE_PORT` | `8443`, or `8123` with `CLICKHOUSE_SECURE` off | The HTTP interface port, not the native TCP port (`9000` or `9440`) |
| `CLICKHOUSE_SECURE` | `true` | `"false"` to reach ClickHouse over plain HTTP, which leaves the password and results unencrypted |
| `CLICKHOUSE_VERIFY` | `true` | `"false"` turns off certificate verification; not for production |
| `CLICKHOUSE_CA_CERT` | none | Path to a PEM bundle for a private CA, mounted with `extraVolumes` and `extraVolumeMounts` |

Keep `replicaCount` at 1 and autoscaling off. A client that speaks an MCP version [before 2026-07-28](https://github.com/ClickHouse/mcp-clickhouse/blob/c74bee9eb369dd90f446ef4e2222d5839e969850/README.md#L11-L13) opens a session in one pod's memory, and a second pod answers it `404 Session not found`.

**Pass your values file with `-f` on every `helm upgrade`.** An upgrade that sets any value without it drops what the file holds.

### Host names it answers for

The server answers 421 to a request whose `Host` header is not on its list. Without any setting the list holds the Service's names from inside the cluster (`clickhouse-mcp`, `clickhouse-mcp.<namespace>`, and the same followed by `.svc` or `.svc.cluster.local`), with or without a port, and `localhost` through `kubectl port-forward`.

Set `env.EXTRA_ALLOWED_HOSTS` for any other name: a Gateway's host name, a `fullnameOverride`, a release name long enough for the chart to cut the Service's name at 63 characters, or a cluster domain other than `cluster.local`. An entry that ends in `:*` matches any port but not the name alone, so give both:

```yaml
env:
  EXTRA_ALLOWED_HOSTS: "mcp.example.com,mcp.example.com:*"
```

Set that variable, not `CLICKHOUSE_MCP_ALLOWED_HOSTS`, which the chart's own `extraEnv` entry overrides. **Your own `extraEnv` replaces the chart's list, and the server then exits**: copy the chart's entries from `helm show values` into yours, or use `extraEnvFrom`.

## Credentials

The Secret holds three keys: `CLICKHOUSE_MCP_AUTH_TOKEN`, `CLICKHOUSE_USER` and `CLICKHOUSE_PASSWORD`. Alternatively, `secrets` in a values file you do not commit makes the chart create the Secret; Helm also stores it in the release record. After you change your own Secret, run `kubectl rollout restart deployment/clickhouse-mcp`.

## Who can call the tools

The server answers 401 to a request without its key. The key proves that a caller may use the server, not who they are: everyone who has it acts as the ClickHouse user in the Secret.

**Never set `CLICKHOUSE_MCP_AUTH_DISABLED` on a Service that others can reach.**

Queries are read-only by default. Under `env`, [`CLICKHOUSE_ALLOW_WRITE_ACCESS: "true"`](https://github.com/ClickHouse/mcp-clickhouse/blob/c74bee9eb369dd90f446ef4e2222d5839e969850/README.md#L563-L571) allows writes, and destructive statements need `CLICKHOUSE_ALLOW_DROP: "true"` as well. The boundary that holds is what you grant the ClickHouse user, so give it read access to what it needs and no more. Make it a user that nothing else shares: [even in read-only mode](https://github.com/ClickHouse/mcp-clickhouse/blob/c74bee9eb369dd90f446ef4e2222d5839e969850/README.md#L567), a caller can cancel that user's queries from other connections.

Traffic is plain HTTP, so the key crosses the network unencrypted. Do not expose the server outside the cluster without TLS in front of it. To limit which pods reach it, see [NetworkPolicy](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#networkpolicy).

## Network access

The server calls your ClickHouse server, at `env.CLICKHOUSE_HOST`; the chart turns off FastMCP's update check. Egress is open by default; if you set `networkPolicy.egress`, allow DNS and the connection to that server.

## What `helm test` proves

It sends a request without a key and passes when the answer is 401: the server is up and refuses it. It does not use a key, list or call a tool, or check that ClickHouse is reachable or accepts the user. The test pod stays after the run: `kubectl delete pod clickhouse-mcp-test`.

## Verify the signature

Each release is signed. Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/clickhouse-mcp-0.1.0/README.md#verify-a-chart-release) before you install.

## Parameters

`helm show values mcp-helm-charts/clickhouse-mcp` prints what this chart sets. Every other value, set at the top level, is in the [full parameter list](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).
