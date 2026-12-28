# perses-mcp

Runs the [Perses MCP server](https://github.com/perses/mcp-server) v0.4.0 on Kubernetes, as a Deployment behind a `ClusterIP` Service, for your Perses server. It runs the Perses project's own image, `persesdev/mcp-server`, pinned by digest, and is read-only by default.

> [!WARNING]
> The server has no authentication of its own. Anyone who can reach the Service can call its tools, with the Perses token you gave it, if any.

## Install, test, connect

Name your Perses server:

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install perses-mcp mcp-helm-charts/perses-mcp --wait \
  --set env.PERMCP_PERSES_SERVER_URL=https://perses.example.com
helm test perses-mcp --logs
kubectl port-forward svc/perses-mcp 8000:8000
```

Point your MCP client at `http://localhost:8000/mcp`, or at `http://perses-mcp.<namespace>.svc.cluster.local:8000/mcp` inside the cluster. These names are for a release called `perses-mcp`; the install notes print them for any other.

## What to set

- **`env.PERMCP_PERSES_SERVER_URL`**: your Perses server. The default, `http://perses.perses.svc:8080`, is a Service `perses` in a namespace `perses`. The chart cannot refuse an install without your address: it succeeds, and `helm test` passes, even when nothing answers at the default.
- **A token**, if your Perses server needs one: see [Credentials](#credentials).
- **Keep one replica.** Sessions live in the pod's memory. The chart does not stop you from raising `replicaCount` or turning on `autoscaling`: do neither.

The server is read-only while `env.PERMCP_READ_ONLY` is `"true"`, the default.

## Credentials

Put the token in a file you do not commit, as `PERMCP_PERSES_SERVER_AUTHORIZATION_CREDENTIALS=<token>`, create a Secret from the file and name it in `existingSecret`:

```bash
kubectl create secret generic perses-mcp-credentials --from-env-file=credentials.env
helm upgrade --install perses-mcp mcp-helm-charts/perses-mcp -f perses-values.yaml --wait
```

```yaml
# perses-values.yaml
env:
  PERMCP_PERSES_SERVER_URL: https://perses.example.com
existingSecret: perses-mcp-credentials
```

Alternatively, `secrets` in a values file you do not commit makes the chart create the Secret; Helm also stores it in the release record. Never put the token in `env`. After you change your own Secret, run `kubectl rollout restart deployment/perses-mcp`.

## Who can call the tools

Anyone who can reach the Service, without signing in. With a token set, **every client acts with that one token**, and so with its account's permissions in Perses. Give it only what every such client may have.

Traffic to the server is plain HTTP. Do not expose it outside the cluster without authentication and TLS in front of it. To limit which pods reach it, see [NetworkPolicy](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#networkpolicy).

## Network access

The server calls the Perses server in `env.PERMCP_PERSES_SERVER_URL`. Egress is open by default; if you set `networkPolicy.egress`, allow DNS and the connection to that server.

## What `helm test` proves

It initializes an MCP session and passes when `tools/list` returns at least one tool. No tool is called and no Perses server is needed, so it does **not** show that the server can reach your Perses server or that the token works. The test pod stays after the run: `kubectl delete pod perses-mcp-test`.

## Verify the signature

Each release is signed. Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/perses-mcp-0.1.0/README.md#verify-a-chart-release) before you install.

## Parameters

`helm show values mcp-helm-charts/perses-mcp` prints what this chart sets. Every other value, set at the top level, is in the [full parameter list](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).
