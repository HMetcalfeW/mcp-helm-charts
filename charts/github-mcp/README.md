# github-mcp

Runs the [GitHub MCP server](https://github.com/github/github-mcp-server) v2.4.2 over HTTP on Kubernetes, as a Deployment behind a `ClusterIP` Service. It runs GitHub's own image, `ghcr.io/github/github-mcp-server`, pinned by digest. **The cluster holds no GitHub token: each client sends its own.**

## Install, test, connect

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install github-mcp mcp-helm-charts/github-mcp --wait
helm test github-mcp --logs
kubectl port-forward svc/github-mcp 8082:8082
```

Point your MCP client at `http://localhost:8082/`, or at `http://github-mcp.<namespace>.svc.cluster.local:8082/` inside the cluster, and set it to send your GitHub token as an `Authorization: Bearer <token>` header. These names are for a release called `github-mcp`; the install notes print them for any other.

## What to set

Nothing is required.

For GitHub Enterprise, set `env.GITHUB_HOST`:

```yaml
env:
  GITHUB_HOST: "<your GitHub Enterprise host>"
```

## Credentials

The server needs no token of yours, so put none in the chart's values or Secrets.

One Secret is optional. The repository and automation delete tools need the key `GITHUB_MCP_SERVER_MRTR_STATE_KEY`; for its value, see the [upstream sources at v2.4.2](https://github.com/github/github-mcp-server/tree/v2.4.2). Put it in a file you do not commit, as `GITHUB_MCP_SERVER_MRTR_STATE_KEY=<value>`, create a Secret from the file and name it in `existingSecret`:

```bash
kubectl create secret generic github-mcp-credentials --from-env-file=credentials.env
helm upgrade --install github-mcp mcp-helm-charts/github-mcp --set existingSecret=github-mcp-credentials --wait
```

Alternatively, `secrets` in a values file you do not commit makes the chart create the Secret; Helm also stores it in the release record. After you change your own Secret, run `kubectl rollout restart deployment/github-mcp`.

## Who can call the tools

Anyone who can reach the Service can connect, and the server answers 401 to a request without a token. Each call then acts with the GitHub account and permissions of the token that client sent.

The chart adds no authentication, and traffic is plain HTTP, so tokens cross the network unencrypted. Do not expose the server outside the cluster without TLS in front of it. To limit which pods reach it, see [NetworkPolicy](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#networkpolicy).

## Network access

The server calls GitHub, or the GitHub Enterprise server in `env.GITHUB_HOST`. Egress is open by default; if you set `networkPolicy.egress`, allow DNS and the connection to that server.

## What `helm test` proves

It sends a request without a token and passes when the answer is 401: the server is up and refuses it. It does not use a token, list or call a tool, or check that GitHub is reachable. The test pod stays after the run: `kubectl delete pod github-mcp-test`.

## Verify the signature

Each release is signed. Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/github-mcp-0.1.0/README.md#verify-a-chart-release) before you install.

## Parameters

`helm show values mcp-helm-charts/github-mcp` prints what this chart sets. Every other value, set at the top level, is in the [full parameter list](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).
