# neo4j-mcp

[![Vulnerabilities in the neo4j-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/neo4j-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/neo4j-mcp.md)

Runs the [Neo4j MCP server](https://github.com/neo4j/mcp) v2.2.0 over HTTP on Kubernetes, as a Deployment behind a `ClusterIP` Service. It runs Neo4j's own image, [`neo4j/mcp`](https://hub.docker.com/r/neo4j/mcp), pinned by digest. **The cluster holds no Neo4j credential: each client sends its own login and its database's address, on every request.** Read-only mode is on and telemetry is off.

The server is licensed under [GPL-3.0](https://github.com/neo4j/mcp/blob/308d856940dc3f017da52de0a8fa47f6ad0e8c4f/LICENSE.txt). The chart itself is Apache-2.0.

## Install, test, connect

**Your own Neo4j, not Aura:** run the two `helm repo` commands, then set [the allowed hosts](#what-to-set) in place of the `helm install` line.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install neo4j-mcp mcp-helm-charts/neo4j-mcp --wait
helm test neo4j-mcp --logs
kubectl port-forward svc/neo4j-mcp 8000:8000
```

Point your MCP client at `http://localhost:8000/db/neo4j/mcp`, or at `http://neo4j-mcp.<namespace>.svc.cluster.local:8000/db/neo4j/mcp` inside the cluster. These names are for a release called `neo4j-mcp`; the install notes print them for any other.

**The path names the database:** `/db/<database>/mcp`. Clients of another database need no chart change; `server.path` is only what the install notes and `helm test` use.

Set each client to send two headers:

```
Authorization: Basic <base64 of user:password>
X-Neo4j-MCP-URI: neo4j+s://<your-database-host>
```

For single sign-on, send `Authorization: Bearer <your-sso-token>` instead; [upstream](https://github.com/neo4j/mcp/blob/308d856940dc3f017da52de0a8fa47f6ad0e8c4f/docs/modules/ROOT/pages/authentication.adoc) supports it with Neo4j Enterprise Edition and Aura only.

The Neo4j server needs the APOC plugin, with its `meta` component. Without it, a client [cannot initialize](https://github.com/neo4j/mcp/blob/308d856940dc3f017da52de0a8fa47f6ad0e8c4f/internal/server/server.go#L381-L417).

## What to set

`NEO4J_MCP_HTTP_ALLOWED_URIS` is the list of hosts a caller can make the pod connect to. Entries are `host[:port]`, with no scheme, separated by commas; the port is 7687 if you leave it out. **The default, `*.databases.neo4j.io`, is Neo4j Aura and lets a caller name any Aura database.** Narrow it to yours:

```yaml
# neo4j-values.yaml
env:
  NEO4J_MCP_HTTP_ALLOWED_URIS: "<your-instance-id>.databases.neo4j.io"
```

For your own Neo4j, set its host instead, such as one in the cluster:

```yaml
# neo4j-values.yaml
env:
  NEO4J_MCP_HTTP_ALLOWED_URIS: "neo4j.<namespace>.svc.cluster.local"
```

```bash
helm upgrade --install neo4j-mcp mcp-helm-charts/neo4j-mcp -f neo4j-values.yaml --wait
```

The host and port in a client's `X-Neo4j-MCP-URI` must match an entry, or the request is answered 400. **Pass your values file with `-f` on every `helm upgrade`.** An upgrade that sets any value without it drops what the file holds, and the allowed hosts go back to Aura.

Do not set `NEO4J_MCP_URI`, `NEO4J_MCP_USERNAME`, `NEO4J_MCP_PASSWORD` or `NEO4J_MCP_DATABASE`: over HTTP the server does not start with any of them.

A query that is still running 15 seconds after the pod is told to stop, such as during an upgrade, is cut off. Raise `terminationGracePeriodSeconds` if yours run longer.

## Credentials

The chart needs none, so put no Neo4j login in its values or in a Secret. The server checks each request's login against the Neo4j that the request names, and runs the query with it.

## Who can call the tools

Anyone who can reach the Service can connect, and the server answers 401 to a request without a login. Each call then acts with the Neo4j account that the client sent.

**That account's own rights are the real limit.** Read-only mode removes the `write-cypher` tool, but `read-cypher` relies on [Neo4j's own classification](https://github.com/neo4j/mcp/blob/308d856940dc3f017da52de0a8fa47f6ad0e8c4f/internal/database/service.go#L163-L166) of a query: a procedure wrongly marked as read-only can still write.

**Logins cross the network in a header, over plain HTTP.** Put TLS in front of the Service, and do not expose the server outside the cluster without it. Do not turn on the server's own TLS: the chart's readiness probe and `helm test` use plain HTTP. For the connection to the database, use `neo4j+s://` or `bolt+s://`: `neo4j://` and `bolt://` are not encrypted.

To limit which pods reach the server, see [NetworkPolicy](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#networkpolicy). The server keeps no sessions, so `replicaCount` above 1 works.

## Network access

The server connects to the Neo4j that each request names, among the allowed hosts. Telemetry is off. Egress is open by default; if you set `networkPolicy.egress`, allow DNS and your database's Bolt port.

## What `helm test` proves

It sends a request without a login and passes when the answer is 401: the server is up and refuses it. It does not use a login, reach a database or check the allowed hosts. The test pod stays after the run: `kubectl delete pod neo4j-mcp-test`.

## Verify the signature

Each release is signed. Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/neo4j-mcp-0.1.0/README.md#verify-a-chart-release) before you install.

## Parameters

`helm show values mcp-helm-charts/neo4j-mcp` prints what this chart sets. Every other value, set at the top level, is in the [full parameter list](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).
