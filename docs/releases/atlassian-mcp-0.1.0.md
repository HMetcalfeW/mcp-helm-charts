First release of `atlassian-mcp`: Jira and Confluence for MCP clients on Kubernetes. It runs
[mcp-atlassian](https://github.com/sooperset/mcp-atlassian) 0.25.2, a community project, not
Atlassian's own, from the project's image pinned by digest, over Streamable HTTP at `/mcp` on
port 8000. It is read-only by default.

## This does not upgrade the `atlassian` chart

`atlassian-mcp` is a new chart. Do not upgrade a release of the withdrawn `atlassian` chart to it.
Remove that release as
[Withdrawn charts](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/SECURITY.md#withdrawn-charts)
says, then install this one.

## Credentials

- **Each client sends its own (default).** The cluster holds none, and a request without them is
  answered 401.
- **One shared account.** The server's own credentials, from a Secret named in `existingSecret`,
  with `ALLOW_GLOBAL_CRED_FALLBACK: "true"`.

With a shared account, **anyone who can reach the Service acts as that Atlassian account**. Restrict
access, keep `READ_ONLY_MODE` on and use an account with few rights.

## Install

Put your sites in `atlassian-values.yaml`, replacing `example.com`:

```yaml
env:
  JIRA_URL: https://jira.example.com
  CONFLUENCE_URL: https://confluence.example.com
  MCP_ALLOWED_URL_DOMAINS: example.com
```

Set `MCP_ALLOWED_URL_DOMAINS`: without it, a caller's URL header can point the server at any
public host. For Cloud, list your own `your-site.atlassian.net`, not all of `atlassian.net`.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install atlassian-mcp mcp-helm-charts/atlassian-mcp --version 0.1.0 -f atlassian-values.yaml --wait
helm test atlassian-mcp
```

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/atlassian-mcp-0.1.0/README.md#verify-a-chart-release)
and add `--verify --keyring ./helm-public.gpg` to the command.

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/atlassian-mcp-0.1.0/charts/atlassian-mcp/README.md)
