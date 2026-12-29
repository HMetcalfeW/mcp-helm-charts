The first release of `argocd-mcp`, a chart of its own for the [Argo CD MCP server](https://github.com/argoproj-labs/mcp-for-argocd) v0.9.1, served over HTTP.

## Highlights

- Read-only by default: the five tools that write are removed.
- **The server does not start without a key of your own.** Clients send it as `Authorization: Bearer <key>`.
- Each client also sends its own Argo CD token, or all share one account through the server's token registry file.
- Stateless, so any replica can answer.

Create the Secret, then install. This writes a new key to a file, which you do not commit, without printing it:

```bash
(umask 077; printf 'MCP_AUTH_TOKEN=%s\n' "$(openssl rand -hex 32)" > credentials.env)
kubectl create secret generic argocd-mcp-credentials --from-env-file=credentials.env
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install argocd-mcp mcp-helm-charts/argocd-mcp --version 0.1.0 --wait \
  --set existingSecret=argocd-mcp-credentials --set env.ARGOCD_BASE_URL=https://argocd.example.com
```

Give `ARGOCD_BASE_URL` no path. Traffic is plain HTTP: do not expose the server outside the cluster without TLS in front of it.

## Upgrading

This is the first release, so there is nothing to upgrade and there are no breaking changes.

To check the signature before you install, follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/argocd-mcp-0.1.0/README.md#verify-a-chart-release).

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/argocd-mcp-0.1.0/charts/argocd-mcp/README.md)
