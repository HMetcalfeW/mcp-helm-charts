First release of `atlassian-mcp`: Jira and Confluence for MCP clients on Kubernetes. It runs
[mcp-atlassian](https://github.com/sooperset/mcp-atlassian) 0.25.2, a community project, not
Atlassian's own, from the project's image pinned by digest, over Streamable HTTP at `/mcp` on
port 8000. It is read-only by default.

## This does not upgrade the `atlassian` chart

`atlassian-mcp` is a new chart. Do not upgrade a release of the withdrawn `atlassian` chart to it.
Remove that release as
[Withdrawn charts](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/SECURITY.md#withdrawn-charts)
says, then install this one.

## Pick how clients sign in

With an `Authorization` header, a product's tools are listed only if the server loaded that product
at startup, which needs its URL and a credential (a placeholder is enough), or
`ATLASSIAN_OAUTH_ENABLE`. Without that the pod is still Ready and `helm test` still passes.
The [chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/atlassian-mcp-0.1.0/charts/atlassian-mcp/README.md)
has the complete values and client headers for:

- **Each user's own credentials** (default): a Cloud API token or OAuth access token, or a Server or
  Data Center personal access token. The cluster holds no real credential, and a request without one
  is answered 401.
- **One shared account.** The server's own credentials, from a Secret named in `existingSecret`,
  with `ALLOW_GLOBAL_CRED_FALLBACK: "true"`. Never combine that setting with placeholders.

With a shared account, **anyone who can reach the Service acts as that Atlassian account**. Upstream
says to use it only when the server is private to one user. Restrict access, keep `READ_ONLY_MODE`
on and use an account with few rights.

## Install

These values are for Cloud, with each user's own API token. Put your site in
`atlassian-values.yaml`:

```yaml
env:
  JIRA_URL: https://your-site.atlassian.net
  CONFLUENCE_URL: https://your-site.atlassian.net/wiki
  MCP_ALLOWED_URL_DOMAINS: your-site.atlassian.net,api.media.atlassian.com
# Placeholders, not credentials: each request's own replace them.
secrets:
  JIRA_USERNAME: unused
  JIRA_API_TOKEN: unused
  CONFLUENCE_USERNAME: unused
  CONFLUENCE_API_TOKEN: unused
```

Set `MCP_ALLOWED_URL_DOMAINS`: without it, a caller's URL header can point the server at any
public host. For Cloud, list your own `your-site.atlassian.net`, not all of `atlassian.net`. The
list also limits redirects, so it names `api.media.atlassian.com`, where upstream's tests show Cloud
attachment downloads redirected. Upstream warns that listed hosts can also receive credentials on
redirected requests.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm upgrade --install atlassian-mcp mcp-helm-charts/atlassian-mcp --version 0.1.0 -f atlassian-values.yaml --wait
helm test atlassian-mcp
```

Each client then sends `Authorization: Basic <base64 of email:api_token>` with each request.
Connect one and look for the Jira or Confluence tools: `helm test` does not show that they are
listed. This chart has not been run against Atlassian.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/atlassian-mcp-0.1.0/README.md#verify-a-chart-release)
and add `--verify --keyring ./helm-public.gpg` to the command.

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/atlassian-mcp-0.1.0/charts/atlassian-mcp/README.md)
