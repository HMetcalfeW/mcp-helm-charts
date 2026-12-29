# atlassian-mcp

[![Vulnerabilities in the atlassian-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/atlassian-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/atlassian-mcp.md)

Runs [mcp-atlassian](https://github.com/sooperset/mcp-atlassian) 0.25.2, an MCP server for Jira and Confluence, on Kubernetes over Streamable HTTP. mcp-atlassian is a community project, not Atlassian's own. The chart uses `ghcr.io/hmetcalfew/images/mcp-atlassian`, pinned by version and digest: [this repository's unofficial repackaging](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/images/README.md) of the project's mcp-atlassian 0.25.2 build (MIT), for linux/amd64 and linux/arm64, with no shell, package manager or other system tools: an `exec` probe or `lifecycle` hook cannot run `sh`, `sleep`, `cat` or `wget` in it. The project does not publish or support it. To run the project's own image instead, see [Go back to upstream's image](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/images/README.md#go-back-to-upstreams-image).

It is **read-only** by default, and each client is meant to send **its own credentials**: unless you choose [one shared account](#e-one-shared-account), the cluster holds no real one.

> [!IMPORTANT]
> This is a new chart, not a new version of the withdrawn `atlassian` chart. Do not upgrade an `atlassian` release to it: remove that one as [Withdrawn charts](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/SECURITY.md#withdrawn-charts) says, then install this as a new release.

## Install

**First pick how your clients sign in.** With an `Authorization` header, a product's tools are listed only if the server loaded that product at startup, which needs its URL and a credential (a placeholder is enough), or `ATLASSIAN_OAUTH_ENABLE`. Without that the pod is still Ready and `helm test` still passes.

| Choice | Your site and clients | What you set |
|--------|-----------------------|--------------|
| [a](#a-cloud-each-users-own-api-token) | Cloud, each user's own API token | site URLs, allowed domains, placeholders |
| [b](#b-cloud-each-users-own-oauth-access-token) | Cloud, each user's own OAuth access token | the OAuth switch, site URLs, allowed domains |
| [c](#c-server-or-data-center-one-product) | Server or Data Center, one product | its URL, allowed domains, a placeholder |
| [d](#d-server-or-data-center-both-products-or-several-sites) | Server or Data Center, both products or several sites | allowed domains |
| [e](#e-one-shared-account) | Clients that cannot send headers | site URLs, allowed domains, a Secret with a real account |

- **A placeholder is not a credential.** It only makes the server load the product, and each request's own credential replaces it.
- **Never set `ALLOW_GLOBAL_CRED_FALLBACK` together with placeholders.**
- An install with no sign-in settings works only for choice d.
- This repository has not run any choice against Atlassian. CI installs dummy settings on kind, among them choice a's for Jira.

Each choice below is a complete `atlassian-values.yaml`. With the one for your choice, install, or change an existing release:

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm upgrade --install atlassian-mcp mcp-helm-charts/atlassian-mcp -f atlassian-values.yaml --wait
helm test atlassian-mcp
kubectl port-forward svc/atlassian-mcp 8000:8000
```

Pass the file with `-f` on every `helm upgrade`: an upgrade that sets any value without it drops what the file holds.

Point your MCP client at `http://localhost:8000/mcp`. Inside the cluster, in the release's namespace, the address is `http://atlassian-mcp:8000/mcp`. **Then look for the Jira or Confluence tools in your client:** `helm test` does not show that they are listed for your clients.

The Service speaks plain HTTP. Add TLS in front of it before these headers cross a network you do not trust.

### a. Cloud, each user's own API token

```yaml
# atlassian-values.yaml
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

Each user creates an [API token](https://id.atlassian.com/manage-profile/security/api-tokens), and their client sends this header with each request:

```http
Authorization: Basic <base64 of email:api_token>
```

For one product only, leave out the other's URL and two placeholders.

Upstream [documents](https://github.com/sooperset/mcp-atlassian/blob/v0.25.2/docs/http-transport.mdx) this header with the Basic settings loaded at startup. That placeholders are enough for those settings comes from reading [its code](https://github.com/sooperset/mcp-atlassian/blob/v0.25.2/src/mcp_atlassian/utils/environment.py): its docs show a placeholder only for personal access tokens.

### b. Cloud, each user's own OAuth access token

For clients that already hold an access token.

```yaml
# atlassian-values.yaml
env:
  ATLASSIAN_OAUTH_ENABLE: "true"
  JIRA_URL: https://your-site.atlassian.net
  CONFLUENCE_URL: https://your-site.atlassian.net/wiki
  MCP_ALLOWED_URL_DOMAINS: your-site.atlassian.net,api.media.atlassian.com
  # Optional: the Cloud ID for a request that names none.
  # ATLASSIAN_OAUTH_CLOUD_ID: replace-with-site-cloud-id
```

```http
Authorization: Bearer <access token>
X-Atlassian-Cloud-Id: <site cloud ID>
```

`X-Atlassian-Cloud-Id` can be left out if `ATLASSIAN_OAUTH_CLOUD_ID` is set. **The allowed domains limit URL headers, not which Cloud IDs a client may name.** After a client refreshes its token, it may get `404 Session not found` and must open a new session.

Upstream's [basic setup](https://github.com/sooperset/mcp-atlassian/blob/v0.25.2/docs/http-transport.mdx) sets no site URLs. They are here because, going by the code, without them or a default Cloud ID the server hides the Jira tools that work only on Cloud.

### c. Server or Data Center, one product

```yaml
# atlassian-values.yaml
env:
  JIRA_URL: https://jira.example.com
  MCP_ALLOWED_URL_DOMAINS: jira.example.com
# A placeholder, not a token: each request's own replaces it.
secrets:
  JIRA_PERSONAL_TOKEN: unused
```

```http
Authorization: Token <personal access token>
```

For Confluence, use `CONFLUENCE_URL` and `CONFLUENCE_PERSONAL_TOKEN`. This one header cannot carry a token for each product: for both, use choice d.

### d. Server or Data Center, both products or several sites

```yaml
# atlassian-values.yaml
env:
  MCP_ALLOWED_URL_DOMAINS: jira.example.com,wiki.example.com
```

Each client names its sites in headers, sends both headers of a pair for each product it uses, and sends no `Authorization` header:

```http
X-Atlassian-Jira-Url: https://jira.example.com
X-Atlassian-Jira-Personal-Token: <Jira personal access token>
X-Atlassian-Confluence-Url: https://wiki.example.com
X-Atlassian-Confluence-Personal-Token: <Confluence personal access token>
```

### e. One shared account

The server holds the credentials and uses them for requests that bring none. Clients send no header.

> [!WARNING]
> **Anyone who can reach the Service, or port-forward to its pod, then acts as that Atlassian account,** with no token of their own. Upstream says to use this only when the server is [private to one user](https://github.com/sooperset/mcp-atlassian/blob/v0.25.2/docs/http-transport.mdx). Restrict who can reach it, keep `READ_ONLY_MODE` on, and use an account with as few rights as the work needs.

Put `KEY=value` lines with real credentials in a file you do not commit, with the keys for your kind of site. Leave out the product you do not use.

| Atlassian | Keys |
|-----------|------|
| Cloud | `JIRA_USERNAME`, `JIRA_API_TOKEN`, `CONFLUENCE_USERNAME`, `CONFLUENCE_API_TOKEN` |
| Server or Data Center | `JIRA_PERSONAL_TOKEN`, `CONFLUENCE_PERSONAL_TOKEN` |

```bash
kubectl create secret generic atlassian-credentials --from-env-file=atlassian.env
```

This file is complete for Cloud. For Server or Data Center, use your own URLs and list only your own domains. Keep no `secrets` block from another choice.

```yaml
# atlassian-values.yaml
env:
  JIRA_URL: https://your-site.atlassian.net
  CONFLUENCE_URL: https://your-site.atlassian.net/wiki
  MCP_ALLOWED_URL_DOMAINS: your-site.atlassian.net,api.media.atlassian.com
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
helm upgrade --install atlassian-mcp mcp-helm-charts/atlassian-mcp -f atlassian-values.yaml --wait
```

A NetworkPolicy works only if the cluster's network plugin enforces it, and it does not stop `kubectl port-forward`. After you change the Secret, run `kubectl rollout restart deployment/atlassian-mcp`.

With a shared account, upstream also refuses a browser request whose `Origin` is neither local nor listed in `FASTMCP_HTTP_ALLOWED_ORIGINS`, a JSON list. That is not authentication.

Any other secret value belongs in the Secret too, never in `env`: an OAuth client secret or access token, a client key password, and custom headers or proxy URLs that carry one.

## The allowed domains

**Set `MCP_ALLOWED_URL_DOMAINS`.** It limits the sites a caller can name in a request header, and the hosts the server follows a redirect to. Without it, a header can point the server at any public host. It takes a comma-separated list, and each entry covers that host and every subdomain of it: `example.com` covers `jira.example.com` ([the matching code](https://github.com/sooperset/mcp-atlassian/blob/v0.25.2/src/mcp_atlassian/utils/urls.py#L274-L303)).

- For Cloud, name your site, such as `your-site.atlassian.net`. `atlassian.net` would admit every site under it, not only yours.
- Cloud also needs `api.media.atlassian.com`: upstream's tests for [Jira](https://github.com/sooperset/mcp-atlassian/blob/v0.25.2/tests/unit/jira/test_attachments.py) and [Confluence](https://github.com/sooperset/mcp-atlassian/blob/v0.25.2/tests/unit/confluence/test_attachments.py) show attachment downloads redirected there. This has not been tried here against Cloud.
- Upstream [warns](https://github.com/sooperset/mcp-atlassian/blob/v0.25.2/docs/http-transport.mdx) that listed hosts can also receive credentials on redirected requests, so list only hosts you trust.
- A `not in allowed domains` error names the host to consider. For a failed attachment download, look in `kubectl logs deployment/atlassian-mcp`: the tool only reports that it failed.
- A listed host name may resolve to a private network address. A header that writes a private IP address is still refused, and so are loopback, link-local and cloud metadata addresses.
- For a scoped Cloud API token, upstream also reads `ATLASSIAN_CLOUD_ID`, and the URLs are then optional. This chart is not tested with it.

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
- for Cloud attachment downloads, `api.media.atlassian.com` on port 443;
- the site a caller names in a URL header, which `MCP_ALLOWED_URL_DOMAINS` limits.

The hosts used with `ATLASSIAN_CLOUD_ID` or OAuth were not checked, so allow and test them yourself. The startup update check, which calls PyPI, is off. Egress is open unless you set `networkPolicy.egress`; if you do, include DNS.

## What `helm test` proves

- **Choices a to d** (`helmTest.expect: unauthorized`): the server is up and answers a request without credentials with 401.
- **One shared account** (`helmTest.expect: tools`): the server lists at least one tool to a request without credentials. Anyone who reaches the Service can do the same.

Neither shows that tools are listed for your clients, that a URL, an account or a token works, or that the server can reach your sites. Connect a client, look for the Jira or Confluence tools and call a read tool.

## Verify the chart

Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/README.md#verify-a-chart-release) with `chart=atlassian-mcp`. The signature covers the chart, which pins the image by digest. The image is signed too: [verify its signature](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/images/README.md#verify-a-signature).

## Links

- [All parameters](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters): set them at the top level, as in `mcp-server`. `helm show values` prints only what this chart changes.
- [mcp-atlassian 0.25.2](https://github.com/sooperset/mcp-atlassian/tree/v0.25.2)
- [Image](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/images/README.md)
