# atlassian-mcp

Runs [mcp-atlassian](https://github.com/sooperset/mcp-atlassian) 0.25.2, an MCP server for Jira and Confluence, on Kubernetes over Streamable HTTP. mcp-atlassian is a community project, not Atlassian's own. The chart uses the project's image, [`ghcr.io/sooperset/mcp-atlassian`](https://ghcr.io/sooperset/mcp-atlassian) (MIT, linux/amd64 and linux/arm64), pinned by version and digest.

It is **read-only** by default, and each client sends **its own credentials**: the cluster holds none.

> [!IMPORTANT]
> This is a new chart, not a new version of the withdrawn `atlassian` chart. Do not upgrade an `atlassian` release to it: remove that one as [Withdrawn charts](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/SECURITY.md#withdrawn-charts) says, then install this as a new release.

## Install

Name your sites in a values file. Replace `example.com` with your own.

```yaml
# atlassian-values.yaml
env:
  JIRA_URL: https://jira.example.com
  CONFLUENCE_URL: https://confluence.example.com
  MCP_ALLOWED_URL_DOMAINS: example.com
```

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install atlassian-mcp mcp-helm-charts/atlassian-mcp -f atlassian-values.yaml --wait
helm test atlassian-mcp
kubectl port-forward svc/atlassian-mcp 8000:8000
```

Point your MCP client at `http://localhost:8000/mcp`. Inside the cluster, in the release's namespace, the address is `http://atlassian-mcp:8000/mcp`.

## Set the URLs and the allowed domains

- Set `JIRA_URL`, `CONFLUENCE_URL` or both under `env`. The chart cannot refuse an install that sets neither.
- **Set `MCP_ALLOWED_URL_DOMAINS`.** A caller can name a site in a request header, and without this setting that header can point the server at any public host. It takes a comma-separated list, and each entry covers that host and every subdomain of it: `example.com` covers `jira.example.com` ([the matching code](https://github.com/sooperset/mcp-atlassian/blob/v0.25.2/src/mcp_atlassian/utils/urls.py#L274-L303)).
  - For Cloud, name your site, such as `your-site.atlassian.net`. `atlassian.net` would admit every site under it, not only yours.
  - A listed host name may resolve to a private network address. A header that writes a private IP address is still refused, and so are loopback, link-local and cloud metadata addresses.
- For a scoped Cloud API token, upstream also reads `ATLASSIAN_CLOUD_ID`, and the URLs are then optional. This chart is not tested with it.

## Credentials

There are two ways. Use the first unless your clients cannot send headers of their own.

### Each client sends its own (default)

The server answers a request without credentials with 401. A client sends one of these with each request:

- an `Authorization` header: `Basic`, `Token` or `Bearer`. It names no site, so set `JIRA_URL` and `CONFLUENCE_URL`; or
- `X-Atlassian-Jira-Personal-Token` with `X-Atlassian-Jira-Url`, and `X-Atlassian-Confluence-Personal-Token` with `X-Atlassian-Confluence-Url`.

See the [upstream project](https://github.com/sooperset/mcp-atlassian/tree/v0.25.2) for which scheme fits your kind of account.

The Service speaks plain HTTP. Add TLS in front of it before these headers cross a network you do not trust.

### One shared account

The server holds the credentials and uses them for requests that bring none.

> [!WARNING]
> **Anyone who can reach the Service, or port-forward to its pod, then acts as that Atlassian account,** with no token of their own. Restrict who can reach it, keep `READ_ONLY_MODE` on, and use an account with as few rights as the work needs.

Put `KEY=value` lines in a file you do not commit, with the keys for your kind of site. Leave out the product you do not use.

| Atlassian | Keys |
|-----------|------|
| Cloud | `JIRA_USERNAME`, `JIRA_API_TOKEN`, `CONFLUENCE_USERNAME`, `CONFLUENCE_API_TOKEN` |
| Server or Data Center | `JIRA_PERSONAL_TOKEN`, `CONFLUENCE_PERSONAL_TOKEN` |

```bash
kubectl create secret generic atlassian-credentials --from-env-file=atlassian.env
```

```yaml
# shared-values.yaml
env:
  ALLOW_GLOBAL_CRED_FALLBACK: "true"
existingSecret: atlassian-credentials
helmTest:
  expect: tools
networkPolicy:
  enabled: true
  # Replace with your client's labels. The default, podSelector: {}, admits every pod in the namespace.
  allowFrom:
    - podSelector:
        matchLabels:
          app: my-agent
```

```bash
helm install atlassian-mcp mcp-helm-charts/atlassian-mcp -f atlassian-values.yaml -f shared-values.yaml --wait
```

A NetworkPolicy works only if the cluster's network plugin enforces it, and it does not stop `kubectl port-forward`. After you change the Secret, run `kubectl rollout restart deployment/atlassian-mcp`.

With a shared account, upstream also refuses a browser request whose `Origin` is neither local nor listed in `FASTMCP_HTTP_ALLOWED_ORIGINS`, a JSON list. That is not authentication.

Any other secret value belongs in the Secret too, never in `env`: an OAuth client secret or access token, a client key password, and custom headers or proxy URLs that carry one.

## Read-only mode

`READ_ONLY_MODE` is `"true"`, which blocks the tools that write. Callers can still read everything the account in use can read.

Turning it off lets callers create, change and **delete** in Jira and Confluence, with the account in use. In 0.25.2, for example, `jira_edit_comment` and `jira_update_issue` can delete. It applies to the whole server, not to one client:

```yaml
env:
  READ_ONLY_MODE: "false"
```

## Keep one replica

The server holds MCP sessions in memory, so a second pod would not know a session the first one opened. Upstream's `STATELESS=true` does not cover its OAuth proxy, 3LO tokens or files, and this chart is not tested with it. Keep `replicaCount: 1` and autoscaling off.

## Files

The root filesystem is read-only. The chart points `HOME`, `MCP_ATLASSIAN_FILES_DIR` and `FASTMCP_HOME` under `/tmp`, an `emptyDir` limited to 128Mi: its content is lost when the pod is replaced, and a pod that fills it can be evicted.

## Network

The server needs to reach:

- cluster DNS;
- your Jira and Confluence sites, on the port in their URLs;
- the site a caller names in a URL header, which `MCP_ALLOWED_URL_DOMAINS` limits.

The hosts used with `ATLASSIAN_CLOUD_ID` or OAuth were not checked, so allow and test them yourself. The startup update check, which calls PyPI, is off. Egress is open unless you set `networkPolicy.egress`; if you do, include DNS.

## What `helm test` proves

- **Each client sends its own** (`helmTest.expect: unauthorized`): the server is up and answers a request without credentials with 401.
- **One shared account** (`helmTest.expect: tools`): the server lists at least one tool to a request without credentials. Anyone who reaches the Service can do the same.

Neither shows that a URL, an account or a token works, or that the server can reach your sites. Call a read tool from your client to check that.

## Verify the chart

Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/README.md#verify-a-chart-release) with `chart=atlassian-mcp`. The signature covers the chart, which pins the image by digest. The image's own signature was not checked.

## Links

- [All parameters](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters): set them at the top level, as in `mcp-server`. `helm show values` prints only what this chart changes.
- [mcp-atlassian 0.25.2](https://github.com/sooperset/mcp-atlassian/tree/v0.25.2)
- [Image](https://ghcr.io/sooperset/mcp-atlassian)
