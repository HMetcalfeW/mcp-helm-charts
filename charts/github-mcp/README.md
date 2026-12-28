# github-mcp

[![Vulnerabilities in the github-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/github-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/github-mcp.md)

Runs the [GitHub MCP server](https://github.com/github/github-mcp-server) v2.4.2 over HTTP on Kubernetes, as a Deployment behind a `ClusterIP` Service. It runs GitHub's own image, `ghcr.io/github/github-mcp-server`, pinned by digest. **The cluster holds no GitHub token: each client sends its own.**

## Install, test, connect

**GitHub Enterprise:** run the two `helm repo` commands, then set [`GITHUB_HOST`](#what-to-set) in place of the `helm install` line, before anyone sends a token.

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

For GitHub Enterprise, set `env.GITHUB_HOST`, **with `https://`**: the server does not accept a host without a scheme. Put it in a values file:

```yaml
# github-values.yaml
env:
  GITHUB_HOST: "https://github.example.com"
```

```bash
helm upgrade --install github-mcp mcp-helm-charts/github-mcp -f github-values.yaml --wait
```

For GitHub Enterprise Cloud with data residency, the host is `https://<your-subdomain>.ghe.com`.

**Pass your values file with `-f` on every `helm upgrade`.** An upgrade that sets any value without it drops what the file holds: without `GITHUB_HOST`, your users' Enterprise tokens would go to github.com.

## Credentials

The server needs no token of yours, so put none in the chart's values or Secrets.

One Secret is optional. The repository and automation delete tools need the key `GITHUB_MCP_SERVER_MRTR_STATE_KEY`: a [Base64-encoded 32-byte key](https://github.com/github/github-mcp-server/blob/v2.4.2/docs/streamable-http.md#multi-round-trip-mutations-and-request-state-encryption). **With a value of any other form the server does not start.** This writes a new key to a file, which you do not commit, without printing it, and creates the Secret:

```bash
(umask 077; printf 'GITHUB_MCP_SERVER_MRTR_STATE_KEY=%s\n' "$(openssl rand -base64 32)" > credentials.env)
kubectl create secret generic github-mcp-credentials --from-env-file=credentials.env
```

Name the Secret in your values file, beside whatever else you have set there, and upgrade:

```yaml
# github-values.yaml: keep your env entries, such as GITHUB_HOST, in this file too
existingSecret: github-mcp-credentials
```

```bash
helm upgrade --install github-mcp mcp-helm-charts/github-mcp -f github-values.yaml --wait
```

Keep the key: a new one cancels confirmations in progress. Alternatively, `secrets` in a values file you do not commit makes the chart create the Secret; Helm also stores it in the release record. After you change your own Secret, run `kubectl rollout restart deployment/github-mcp`.

## Who can call the tools

Anyone who can reach the Service can connect, and the server answers 401 to a request without a token. Each call then acts with the GitHub account and permissions of the token that client sent.

**The tools that write are on by default**, so a client can change on GitHub what its token allows. For a read-only server, set `GITHUB_READ_ONLY` under `env` in your values file:

```yaml
env:
  GITHUB_READ_ONLY: "true"
```

The chart adds no authentication, and traffic is plain HTTP, so tokens cross the network unencrypted. Do not expose the server outside the cluster without TLS in front of it. To limit which pods reach it, see [NetworkPolicy](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#networkpolicy).

## Network access

The server calls GitHub, or the GitHub Enterprise server in `env.GITHUB_HOST`. Egress is open by default; if you set `networkPolicy.egress`, allow DNS and the connection to that server.

## What `helm test` proves

It sends a request without a token and passes when the answer is 401: the server is up and refuses it. It does not use a token, list or call a tool, or check that GitHub is reachable. The test pod stays after the run: `kubectl delete pod github-mcp-test`.

## Verify the signature

Each release is signed. Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/github-mcp-0.1.1/README.md#verify-a-chart-release) before you install.

## Parameters

`helm show values mcp-helm-charts/github-mcp` prints what this chart sets. Every other value, set at the top level, is in the [full parameter list](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).
