# mongodb-mcp

[![Vulnerabilities in the mongodb-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/mongodb-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/mongodb-mcp.md)

Runs the [MongoDB MCP server](https://github.com/mongodb-js/mongodb-mcp-server) 3.6.0 over HTTP on Kubernetes, as a Deployment behind a `ClusterIP` Service. It runs MongoDB's own image, [`mongodb/mongodb-mcp-server`](https://hub.docker.com/r/mongodb/mongodb-mcp-server), pinned by digest. Read-only mode is on, telemetry is off and a NetworkPolicy limits who connects.

> [!WARNING]
> **The server asks clients for no login, and everyone who connects uses the one MongoDB account you configure.** Upstream designs it for "single-user, localhost (or private) deployments" and says: "**Do not** run the CLI tool as a shared, internet-facing endpoint without adding your own authentication and identity layer in front of it." The image runs that CLI tool. See [Deployment Constraints](https://github.com/mongodb-js/mongodb-mcp-server/blob/30a862626256f0127364a8b1bbb47fe00eb89f1b/README.md#L968-L977).

## Install, test, connect

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install mongodb-mcp mcp-helm-charts/mongodb-mcp --wait
helm test mongodb-mcp --logs
kubectl port-forward svc/mongodb-mcp 8000:8000
```

Point your MCP client at `http://localhost:8000/mcp`, or at `http://mongodb-mcp.<namespace>.svc.cluster.local:8000/mcp` inside the cluster. These names are for a release called `mongodb-mcp`; the install notes print them for any other.

This install reaches no database until you give it a connection string.

## What to set

Set `MDB_MCP_CONNECTION_STRING`, in a Secret. Make a MongoDB user for this server, with read access to only the databases your clients need. Read-only mode limits the tools the server offers. It is not a substitute for that user's rights.

Without the connection string the server starts and lists tools, but reaches no database. With one that is not well formed, it does not start.

Keep `replicaCount` at 1: sessions live in the pod's memory.

## Credentials

Create a file that only you can read and that you do not commit:

```bash
(umask 077 && touch credentials.env)
```

In an editor, add one line: `MDB_MCP_CONNECTION_STRING=`, then your connection string, with no quotes. Create the Secret from the file, so that the string is never on a command line:

```bash
kubectl create secret generic mongodb-mcp-credentials --from-env-file=credentials.env
```

Name the Secret in your values file, beside whatever else you have set there, and upgrade:

```yaml
# mongodb-values.yaml
existingSecret: mongodb-mcp-credentials
```

```bash
helm upgrade --install mongodb-mcp mcp-helm-charts/mongodb-mcp -f mongodb-values.yaml --wait
```

Pass the file with `-f` on every `helm upgrade`: an upgrade that sets any value without it drops what the file holds. Alternatively, `secrets` in a values file you do not commit makes the chart create the Secret; Helm also stores it in the release record. Never put a credential in `nativeArgs` or `env`. After you change your own Secret, run `kubectl rollout restart deployment/mongodb-mcp`.

### A shared header

Optionally, the server refuses every request that lacks a header you choose. `MDB_MCP_HTTP_HEADERS` is a JSON object of header names and values. This adds it to `credentials.env`, with a new random value that is not printed:

```bash
(umask 077; printf '\nMDB_MCP_HTTP_HEADERS={"x-mcp-key":"%s"}\n' "$(openssl rand -hex 32)" >> credentials.env)
```

Create the Secret from the file after this step; if the Secret exists already, delete it first and restart the Deployment afterwards. The `helm test` pod sends no header, so turn the test off:

```yaml
# mongodb-values.yaml
existingSecret: mongodb-mcp-credentials
helmTest:
  enabled: false
```

Each client then sends `x-mcp-key` with the value in the file. A request without it, or with another value, is answered 403. Every client shares the one value, so it does not tell them apart.

### Atlas API tools

The Atlas tools appear only with an Atlas service account. Add `MDB_MCP_API_CLIENT_ID` and `MDB_MCP_API_CLIENT_SECRET` to the Secret. Every client then acts with that account's access, so give it the least that works.

The chart disables the connect tools: `connect`, `disconnect` and `atlas-connect-cluster`. To offer them, remove the chart's entry:

```yaml
env:
  MDB_MCP_DISABLED_TOOLS: null
```

**Any caller can then make the pod connect to any host**, because `connect` takes a connection string from the caller. `atlas-connect-cluster` also changes your Atlas project, even in read-only mode: it creates a temporary database user that can read every database on the cluster, and adds the pod's public IP address to the project's access list.

## Who can call the tools

Anyone who can reach the Service, without signing in. Every client acts with the access of the configured MongoDB user and Atlas service account.

The chart's NetworkPolicy admits pods in the release's namespace, and the `helm test` pod. It needs a network plugin that enforces NetworkPolicy, and it does not stop `kubectl port-forward`. For clients in another namespace, add a peer. Your list replaces the chart's, so keep the first entry if you still want it:

```yaml
networkPolicy:
  allowFrom:
    - podSelector: {}
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: agents
```

Traffic is plain HTTP. Do not expose the server outside the cluster without authentication and TLS in front of it. See [NetworkPolicy](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#networkpolicy).

## Network access

- The server connects to the MongoDB deployment in your connection string.
- With Atlas API credentials, it calls `https://cloud.mongodb.com/`.
- The tools `search-knowledge` and `list-knowledge-sources` call `https://knowledge.mongodb.com/api/v1/`, so what a caller searches for leaves your cluster. To turn them off, set `env.MDB_MCP_DISABLED_TOOLS` to `"connect,assistant"`.

Telemetry is off. Egress is open by default; if you set `networkPolicy.egress`, allow DNS and the connections above that you use.

## What `helm test` proves

It initializes an MCP session and passes when `tools/list` returns at least one tool. No tool is called, so it reaches no database and checks no credential. The test pod stays after the run: `kubectl delete pod mongodb-mcp-test`.

## Verify the signature

Each release is signed. Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mongodb-mcp-0.2.0/README.md#verify-a-chart-release) before you install.

## Parameters

`helm show values mcp-helm-charts/mongodb-mcp` prints what this chart sets. Every other value, set at the top level, is in the [full parameter list](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).
