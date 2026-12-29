# argocd-mcp

[![Vulnerabilities in the argocd-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/argocd-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/argocd-mcp.md)

Runs the [Argo CD MCP server](https://github.com/argoproj-labs/mcp-for-argocd) v0.9.1 over HTTP on Kubernetes, as a Deployment behind a `ClusterIP` Service. It runs the project's own image, `ghcr.io/argoproj-labs/mcp-for-argocd`, pinned by digest. It is read-only by default.

> [!WARNING]
> **The server's key is a shared secret: it proves that a caller may use the server, not who they are.** Give the Argo CD account behind each call only what it needs, and do not expose the server outside the cluster without TLS in front of it.

## Install, test, connect

**The server does not start without a key of your own, `MCP_AUTH_TOKEN`, so create its Secret first.** An install without it never becomes Ready, and `kubectl logs deployment/argocd-mcp` shows `Refusing to bind to 0.0.0.0 without inbound authentication`. This writes a new key to a file, which you do not commit, without printing it, and creates the Secret:

```bash
(umask 077; printf 'MCP_AUTH_TOKEN=%s\n' "$(openssl rand -hex 32)" > credentials.env)
kubectl create secret generic argocd-mcp-credentials --from-env-file=credentials.env
```

Name the Secret and your Argo CD server in a values file:

```yaml
# argocd-values.yaml
existingSecret: argocd-mcp-credentials
env:
  ARGOCD_BASE_URL: "https://argocd.example.com"
```

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install argocd-mcp mcp-helm-charts/argocd-mcp -f argocd-values.yaml --wait
helm test argocd-mcp --logs
kubectl port-forward svc/argocd-mcp 3000:3000
```

Point your MCP client at `http://localhost:3000/mcp`, or at `http://argocd-mcp.<namespace>.svc.cluster.local:3000/mcp` inside the cluster. These names are for a release called `argocd-mcp`; the install notes print them for any other. Set the client to send two headers:

- `Authorization: Bearer <key>`, with the value of `MCP_AUTH_TOKEN` from `credentials.env`.
- `x-argocd-api-token: <token>`, with the caller's own Argo CD token. Calls then run as that caller's Argo CD account. For one account that all callers share, see [One shared Argo CD account](#one-shared-argo-cd-account).

## What to set

`env.ARGOCD_BASE_URL` is your Argo CD server's address. **Give it no path: an address with a path [does not work in v0.9.1](https://github.com/argoproj-labs/mcp-for-argocd/blob/v0.9.1/src/argocd/http.ts#L86-L91).**

**Pass your values file with `-f` on every `helm upgrade`.** An upgrade that sets any value without it drops what the file holds.

Your own `env` entries, `extraVolumes` and `extraVolumeMounts` go beside what the chart sets. `nativeArgs` replaces the whole list of arguments. The chart passes `--stateless`, so with a higher `replicaCount` any replica can answer.

### A private certificate authority

If your Argo CD server's certificate is signed by a private CA, mount the CA's certificate as a PEM file and name it in [`NODE_EXTRA_CA_CERTS`](https://github.com/nodejs/node/blob/v24.24.0/doc/api/cli.md#node_extra_ca_certsfile):

```bash
kubectl create configmap argocd-mcp-ca --from-file=ca.pem
```

```yaml
# argocd-values.yaml: keep existingSecret and ARGOCD_BASE_URL in this file too
env:
  NODE_EXTRA_CA_CERTS: /etc/argocd-ca/ca.pem
extraVolumes:
  - name: argocd-ca
    configMap:
      name: argocd-mcp-ca
extraVolumeMounts:
  - name: argocd-ca
    mountPath: /etc/argocd-ca
    readOnly: true
```

A tool result that says only `fetch failed` can mean that the server does not trust Argo CD's certificate.

## Credentials

The Secret `argocd-mcp-credentials` holds `MCP_AUTH_TOKEN`, a key that you make up, with no spaces in it. Alternatively, `secrets` in a values file you do not commit makes the chart create the Secret; Helm also stores it in the release record. After you change your own Secret, run `kubectl rollout restart deployment/argocd-mcp`.

Use an Argo CD account with low privileges, whether each caller has their own or all share one.

**With a wrong or expired Argo CD token, `list_applications` returns an empty list instead of an error in v0.9.1.** The server [ignores the HTTP status](https://github.com/argoproj-labs/mcp-for-argocd/blob/v0.9.1/src/argocd/http.ts#L34-L43) of Argo CD's answer, so check the token before you trust an empty list. Upstream [fixed this](https://github.com/argoproj-labs/mcp-for-argocd/pull/177) after v0.9.1.

### One shared Argo CD account

For a shared account, use the server's [token registry](https://github.com/argoproj-labs/mcp-for-argocd/blob/v0.9.1/src/server/tokenRegistry.ts), a file that ties each token to one Argo CD address. Write it as `token-registry.json`, with the same address as `ARGOCD_BASE_URL`, and do not commit it:

```json
[
  { "baseUrl": "https://argocd.example.com", "token": "<the shared account's Argo CD token>" }
]
```

```bash
kubectl create secret generic argocd-mcp-token-registry --from-file=token-registry.json
```

Mount the Secret and name the file:

```yaml
# argocd-values.yaml
existingSecret: argocd-mcp-credentials
env:
  ARGOCD_BASE_URL: "https://argocd.example.com"
  ARGOCD_TOKEN_REGISTRY_PATH: /etc/argocd-mcp/token-registry.json
extraVolumes:
  - name: token-registry
    secret:
      secretName: argocd-mcp-token-registry
extraVolumeMounts:
  - name: token-registry
    mountPath: /etc/argocd-mcp
    readOnly: true
```

With a private CA as well, put both volumes and both mounts in these two lists. Then upgrade:

```bash
helm upgrade --install argocd-mcp mcp-helm-charts/argocd-mcp -f argocd-values.yaml --wait
```

Clients now need only the `Authorization` header. **Everyone with the server's key acts as the shared account.** The server does not start if the file is missing or is not a JSON array of entries, each with a `baseUrl` and a `token`.

## Who can call the tools

The server answers 401 to a request without its key. Anyone who has the key can connect, and each call acts with the permissions of the Argo CD account whose token it uses.

**Read-only mode is on by default.** It [removes the five tools that write](https://github.com/argoproj-labs/mcp-for-argocd/blob/v0.9.1/src/server/server.ts#L278-L388): `create_application`, `update_application`, `delete_application`, `sync_application` and `run_resource_action`. What is left still shows logs, events and manifests. To allow writes, set `MCP_READ_ONLY` under `env` in your values file:

```yaml
env:
  MCP_READ_ONLY: "false"
```

Traffic is plain HTTP, so the key and the Argo CD tokens cross the network unencrypted. Do not expose the server outside the cluster without TLS in front of it. To limit which pods reach it, see [NetworkPolicy](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#networkpolicy).

## Network access

The server calls your Argo CD server, at `env.ARGOCD_BASE_URL`. Egress is open by default; if you set `networkPolicy.egress`, allow DNS and the connection to that server.

## What `helm test` proves

It sends a request without a key and passes when the answer is 401: the server is up and refuses it. It does not use a key or a token, list or call a tool, or check that Argo CD is reachable. The test pod stays after the run: `kubectl delete pod argocd-mcp-test`.

## Verify the signature

Each release is signed. Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/argocd-mcp-0.2.0/README.md#verify-a-chart-release) before you install.

## Parameters

`helm show values mcp-helm-charts/argocd-mcp` prints what this chart sets. Every other value, set at the top level, is in the [full parameter list](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).
