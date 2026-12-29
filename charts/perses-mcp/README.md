# perses-mcp

[![Vulnerabilities in the perses-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/perses-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/perses-mcp.md)

Runs the [Perses MCP server](https://github.com/perses/mcp-server) v0.4.0 on Kubernetes, as a Deployment behind a `ClusterIP` Service, for your Perses server. It runs the Perses project's own image, `persesdev/mcp-server`, pinned by digest, and is read-only by default.

> [!WARNING]
> The server has no authentication of its own. Anyone who can reach the Service can call its tools, with the Perses account you gave it, if any.

## Install, test, connect

Name your Perses server in a values file:

```yaml
# perses-values.yaml
env:
  PERMCP_PERSES_SERVER_URL: https://perses.example.com
```

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm upgrade --install perses-mcp mcp-helm-charts/perses-mcp -f perses-values.yaml --wait
helm test perses-mcp --logs
kubectl port-forward svc/perses-mcp 8000:8000
```

Pass the file with `-f` on every `helm upgrade`: an upgrade that sets any value without it drops what the file holds, and the server goes back to the default Perses address.

Point your MCP client at `http://localhost:8000/mcp`, or at `http://perses-mcp.<namespace>.svc.cluster.local:8000/mcp` inside the cluster. These names are for a release called `perses-mcp`; the install notes print them for any other.

## What to set

- **`env.PERMCP_PERSES_SERVER_URL`**: your Perses server. The default, `http://perses.perses.svc:8080`, is a Service `perses` in a namespace `perses`. The chart cannot refuse an install without your address: it succeeds, and `helm test` passes, even when nothing answers at the default.
- **A sign-in**, if your Perses server needs one: see [Credentials](#credentials).
- **Keep one replica.** Sessions live in the pod's memory. The chart does not stop you from raising `replicaCount` or turning on `autoscaling`: do neither.

The server is read-only while `env.PERMCP_READ_ONLY` is `"true"`, the default.

## Credentials

If authentication is on in your Perses server, give this server **one** way to sign in, from a Secret. **Set only one method: the server refuses to start with two.** [Upstream's configuration](https://github.com/perses/mcp-server/blob/v0.4.0/docs/configuration.md#perses_server-config) has them all.

### A Perses user

For a user of Perses's native provider. The server logs in and renews its session itself. Put these lines in a file you do not commit:

```text
PERMCP_PERSES_SERVER_NATIVE_AUTH_LOGIN=<login>
PERMCP_PERSES_SERVER_NATIVE_AUTH_PASSWORD=<password>
```

Create a Secret from the file:

```bash
kubectl create secret generic perses-mcp-credentials --from-env-file=credentials.env
```

Name the Secret in your values file:

```yaml
# perses-values.yaml
env:
  PERMCP_PERSES_SERVER_URL: https://perses.example.com
existingSecret: perses-mcp-credentials
```

Then upgrade:

```bash
helm upgrade --install perses-mcp mcp-helm-charts/perses-mcp -f perses-values.yaml --wait
```

### OAuth client credentials

For a Perses server that signs in through an OIDC or OAuth provider. The server asks for a new token when one expires. Put `PERMCP_PERSES_SERVER_OAUTH_CLIENTID` and `PERMCP_PERSES_SERVER_OAUTH_CLIENTSECRET` lines in the file and create the Secret with the command above. In Perses, the user for this account is named after the client ID: bind it to a [role](https://perses.dev/docs/perses/latest/concepts/authorization/) to give it permissions.

Then use this values file. The token URL is Perses's own, not your provider's:

```yaml
# perses-values.yaml
env:
  PERMCP_PERSES_SERVER_URL: https://perses.example.com
  PERMCP_PERSES_SERVER_OAUTH_TOKENURL: https://perses.example.com/api/auth/providers/oidc/<slug_id>/token
  PERMCP_PERSES_SERVER_OAUTH_AUTHSTYLE: "2"
existingSecret: perses-mcp-credentials
```

For an OAuth provider, the path has `oauth` in place of `oidc`. Then upgrade:

```bash
helm upgrade --install perses-mcp mcp-helm-charts/perses-mcp -f perses-values.yaml --wait
```

### A static token

Use this only to try the server: a Perses token expires (after 15 minutes by default, the `access_token_ttl`), the server cannot renew it, and its requests then fail. Put a `PERMCP_PERSES_SERVER_AUTHORIZATION_CREDENTIALS=<token>` line in the file, then create the Secret, set the values file and upgrade as for [a Perses user](#a-perses-user).

### Change the Secret or the method

`kubectl create secret` fails if the Secret exists: delete it first (`kubectl delete secret perses-mcp-credentials`), or use another name and set it in `existingSecret`. Use the new method's values file and upgrade, then run `kubectl rollout restart deployment/perses-mcp`, which makes the pod read a changed Secret.

Alternatively, `secrets` in a values file you do not commit makes the chart create the Secret; Helm also stores it in the release record. Never put a password, client secret or token in `env`.

## Who can call the tools

Anyone who can reach the Service, without signing in. With credentials set, **every client acts as that one account**, with its permissions in Perses. Give it only what every such client may have.

Traffic to the server is plain HTTP. Do not expose it outside the cluster without authentication and TLS in front of it. To limit which pods reach it, see [NetworkPolicy](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#networkpolicy).

## Network access

The server calls the Perses server in `env.PERMCP_PERSES_SERVER_URL`. Egress is open by default; if you set `networkPolicy.egress`, allow DNS and the connection to that server.

## What `helm test` proves

It initializes an MCP session and passes when `tools/list` returns at least one tool. No tool is called and no Perses server is needed, so it does **not** show that the server can reach your Perses server or that the sign-in works. The test pod stays after the run: `kubectl delete pod perses-mcp-test`.

## Verify the signature

Each release is signed. Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/perses-mcp-0.2.0/README.md#verify-a-chart-release) before you install.

## Parameters

`helm show values mcp-helm-charts/perses-mcp` prints what this chart sets. Every other value, set at the top level, is in the [full parameter list](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).
