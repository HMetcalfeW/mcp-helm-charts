# mcp-server

A generic Helm chart for running one [Model Context Protocol](https://modelcontextprotocol.io) (MCP) server on Kubernetes. It creates a Deployment, a `ClusterIP` Service and a ServiceAccount, plus a ConfigMap and a Secret when you set environment variables or secrets.

It has two modes:

- **`supergateway`** (default): your server speaks MCP over stdio, and [supergateway](https://github.com/supercorp-ai/supergateway) serves it over HTTP.
- **`native`**: your server speaks HTTP itself, and the chart runs it directly.

## No authentication

**The chart adds no authentication.** In supergateway mode the endpoint has none, so any pod that can reach the Service can call the server's tools, using whatever credentials you gave the server. In native mode, only the server's own authentication protects it.

The chart creates no NetworkPolicy and no Ingress. Restrict who can reach the Service with your own NetworkPolicy, and do not expose it outside the cluster without an authenticating proxy in front.

## Install

Supergateway mode needs three settings that the chart's defaults do not have. Save them as `supergateway-values.yaml`. The supergateway examples below use them.

```yaml
# supergateway-values.yaml
env:
  HOME: /tmp
server:
  extraArgs:
    - --stateful
    - --sessionTimeout
    - "300000"
resources:
  limits:
    memory: 2Gi
```

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install fetch mcp-helm-charts/mcp-server \
  -f supergateway-values.yaml \
  --set command="uvx mcp-server-fetch"
```

The chart's defaults have none of these. Without them, requests fail while `/health` still returns 200:

- **`HOME: /tmp`.** Without it, `uvx` cannot create its cache in `/.cache/uv`, because the root filesystem is read-only. Every MCP request gets an empty HTTP 200, the pod stays Ready, and its log shows "Read-only file system".
- **Session mode.** `--stateful` keeps one server process for each client session. Without it, supergateway 3.4.1 starts a new server process for each `streamableHttp` request and does not stop it. In the test, after about seven requests the container hit its memory limit, processes were killed, and later requests got an empty 200. `--sessionTimeout` stops an idle session after that many milliseconds; `300000` is five minutes. Without it, a session stays until its client closes it. After a timeout, supergateway answers the old session with HTTP 400, and the client must open a new one; some clients may not do that by themselves. A client that holds a `GET` stream open does not time out.
- **`resources.limits.memory: 2Gi`.** Each open session runs its own copy of the server. With `mcp-server-fetch` at the chart's default of 512Mi, opening a second session got server processes killed. In the test, with every session calling the tool at once, 1Gi was enough for two sessions and 2Gi for four. Six sessions at 2Gi crashed supergateway. A client that reconnects opens another session while the old one waits for its timeout. Set the limit for your server and for the sessions you expect to be open at once. When a container runs out of memory, Kubernetes 1.28 and later can kill all of it, which ends every session.

These results come from a container test of `uvx mcp-server-fetch` on the default image, as UID 10001, with a read-only root filesystem. The session counts were measured with swap off. `npx`, the `sse` transport and a real cluster were not tested, and other servers need different amounts of memory.

The MCP endpoint inside the cluster is `http://fetch-mcp-server.<namespace>.svc.cluster.local:8000/mcp`. To try it from your machine:

```bash
kubectl port-forward svc/fetch-mcp-server 8000:8000
```

## Supergateway mode

`command` is required. It is one string, which supergateway runs in a shell. The default image, `supercorp/supergateway:3.4.1-uvx`, has both `uvx` and `npx`.

```yaml
# fetch-values.yaml
command: "uvx mcp-server-fetch"
env:
  HOME: /tmp
server:
  transport: streamableHttp
  extraArgs:
    - --stateful
    - --sessionTimeout
    - "300000"
    - --logLevel
    - info
resources:
  limits:
    memory: 2Gi
```

```bash
helm install fetch mcp-helm-charts/mcp-server -f fetch-values.yaml
```

A `server.extraArgs` list replaces any earlier one, so keep the session flags in every list you write.

| `server.transport` | Endpoint path |
|--------------------|---------------|
| `streamableHttp` (default) | `/mcp` |
| `sse` | `/sse` |

The notes printed after install show `/mcp` for both transports. With `sse`, use `/sse`.

Things to know:

- `uvx` and `npx` download the package when they run it, so the pod needs network access to the package registry. A package name without a version gets the newest release.
- A Ready pod does not prove the server works. `/health` answers without talking to your command, and with `streamableHttp` the command starts only when a request arrives. Make a real tool call and read `kubectl logs`.
- `/tmp` is the only writable path, which is why `HOME` points there. If the logs still show a write error elsewhere, point that tool at `/tmp` through `env`.
- With `sse`, all clients share one server process, and supergateway sends every response to every connected client. Use it for a single client.
- Keep `replicaCount` at `1` in session mode. A session exists only in the pod that opened it, and supergateway answers a session it does not know with HTTP 400. A pod restart ends every open session. With `sse`, a request that reaches another pod gets HTTP 503.

`nativeCommand` and `nativeArgs` are ignored in this mode.

## Native mode

Set `mode: native`, your image and `nativeCommand`. `nativeCommand` is required and becomes the container's `command`; `nativeArgs` becomes its `args`.

Set both `image.repository` and `image.tag`. If you set only the repository, the tag stays `3.4.1-uvx`.

The chart does not tell your server where to listen. Configure the server to listen on `0.0.0.0` and on `server.port`.

```yaml
# native-values.yaml
mode: native
image:
  repository: registry.example.com/my-mcp-server
  tag: "1.0.0"
nativeCommand:
  - python
  - -m
nativeArgs:
  - my_mcp_server
  - --host
  - "0.0.0.0"
  - --port
  - "8000"
# For a server with no HTTP /health path, probe the TCP port instead.
startupProbe:
  tcpSocket:
    port: http
livenessProbe:
  tcpSocket:
    port: http
readinessProbe:
  tcpSocket:
    port: http
```

```bash
helm install my-server mcp-helm-charts/mcp-server -f native-values.yaml
```

`command`, `server.transport`, `server.healthEndpoint` and `server.extraArgs` are ignored in this mode.

## Environment variables and secrets

`env` holds non-sensitive settings. The chart puts them in a ConfigMap. Values must be strings, so quote numbers and booleans, or use `--set-string`.

### Use an existing Secret (recommended)

Create the Secret yourself, or with a tool such as External Secrets Operator or Sealed Secrets. Each key becomes an environment variable. For example, put `API_TOKEN=...` lines in a local file that you do not commit:

```bash
kubectl create secret generic my-server-credentials --from-env-file=credentials.env
```

Then name the Secret:

```bash
helm install fetch mcp-helm-charts/mcp-server \
  -f supergateway-values.yaml \
  --set command="uvx mcp-server-fetch" \
  --set existingSecret=my-server-credentials \
  --set env.LOG_LEVEL=info
```

The pod does not restart when you change this Secret. Restart it yourself:

```bash
kubectl rollout restart deployment/fetch-mcp-server
```

### Let the chart create the Secret

Put the values in a file that you do not commit, rather than on the command line:

```yaml
# secret-values.yaml
secrets:
  API_TOKEN: "replace-me"
```

```bash
helm install fetch mcp-helm-charts/mcp-server \
  -f supergateway-values.yaml \
  --set command="uvx mcp-server-fetch" \
  -f secret-values.yaml
```

Helm also stores these values in its release record in the cluster.

Do not set both `secrets` and `existingSecret`. The chart uses `existingSecret` and drops `secrets` without an error.

If the same key is in `env` and in the Secret, the Secret wins. When `env` or the chart's Secret changes, `helm upgrade` restarts the pod.

## Probes

All three probes request HTTP `GET /health` on the `http` port by default, in both modes.

- **Different path.** `server.healthEndpoint` only tells supergateway which path to serve; the probes do not follow it. If you change it, change all three probe paths too:

  ```yaml
  # healthz-values.yaml
  server:
    healthEndpoint: /healthz
  startupProbe:
    httpGet:
      path: /healthz
  livenessProbe:
    httpGet:
      path: /healthz
  readinessProbe:
    httpGet:
      path: /healthz
  ```

  ```bash
  helm install fetch mcp-helm-charts/mcp-server \
    -f supergateway-values.yaml \
    --set command="uvx mcp-server-fetch" \
    -f healthz-values.yaml
  ```

- **Different handler.** Set `tcpSocket`, `exec` or `grpc` on a probe and it replaces the default `httpGet`. You do not need to null `httpGet`. If you set more than one, the chart renders the first of `tcpSocket`, `exec`, `grpc`.

  ```bash
  helm install fetch mcp-helm-charts/mcp-server \
    -f supergateway-values.yaml \
    --set command="uvx mcp-server-fetch" \
    --set startupProbe.tcpSocket.port=http \
    --set livenessProbe.tcpSocket.port=http \
    --set readinessProbe.tcpSocket.port=http
  ```

- **Timing.** Set `failureThreshold`, `periodSeconds` and the other timing fields on their own; the handler stays.
- **Disabling.** Probes cannot be disabled. Setting one to `null` fails to render.

## Extra ports

A native server that serves several MCP endpoints from one process, one per port, lists the extra ones in `extraPorts`. Each entry adds a named container port and a Service port that targets it. `servicePort` defaults to `containerPort`. Probes stay on `server.port`.

```yaml
# ports-values.yaml
mode: native
image:
  repository: registry.example.com/my-mcp-server
  tag: "1.0.0"
nativeCommand:
  - my-mcp-server
extraPorts:
  - name: second
    containerPort: 8001
```

```bash
helm install my-server mcp-helm-charts/mcp-server -f ports-values.yaml
```

Give every entry a unique name other than `http`, and ports that are not already in use. The chart does not check this; the Kubernetes API rejects some clashes at install time.

## Upgrades

- With `env`, or with `secrets` and no `existingSecret`, the pod restarts on any chart version change, such as 0.3.1 to 0.3.2, even if your values are the same. The checksum annotations cover the `helm.sh/chart` label, which holds the chart version.
- Changing `nameOverride` on an existing release changes the Deployment's selector, which is immutable. If the resource names stay the same (with `fullnameOverride` set, or a release name that contains both the old and the new chart name), the upgrade is expected to fail and needs a reinstall. Otherwise the resources are expected to be replaced under new names, so clients need the new address.

## Security

- **In supergateway mode, MCP traffic reaches the pod logs.** At its default `info` log level, supergateway 3.4.1 logs the `command` string, every request in full, and responses (in full with `streamableHttp`; `sse` prints nested content as `[Object]`). Treat `kubectl logs` output as sensitive. Never put a credential in `command` or `server.extraArgs`: both are also in the pod spec. Use `existingSecret` or `secrets` instead. Adding `--logLevel` and `none` to your `server.extraArgs` list stops this logging, but hides errors too.
- The container runs as UID and GID 10001, as non-root, with a read-only root filesystem, no capabilities, no privilege escalation and the `RuntimeDefault` seccomp profile.
- `/tmp` is an `emptyDir`. In supergateway mode it is held in memory with a 512Mi limit, and what it holds counts against the container's memory limit, which is also 512Mi by default. In native mode it is on disk with a 128Mi limit. Neither is configurable.
- The chart creates a ServiceAccount with no permissions of its own, but the pod still mounts its API token. The chart has no setting for this. To turn it off, create a ServiceAccount with `automountServiceAccountToken: false`, then set `serviceAccount.create=false` and `serviceAccount.name` to its name.

## Parameters

The schema does not reject unknown keys, so a misspelled parameter is ignored without an error.

| Parameter | Description | Default |
|-----------|-------------|---------|
| `mode` | `supergateway` or `native` | `supergateway` |
| `command` | Stdio server command; required in supergateway mode | `""` |
| `nativeCommand` | Container command; required in native mode | `[]` |
| `nativeArgs` | Container args in native mode | `[]` |
| `image.repository` | Image repository | `supercorp/supergateway` |
| `image.tag` | Image tag | `3.4.1-uvx` |
| `image.pullPolicy` | `Always`, `IfNotPresent` or `Never` | `IfNotPresent` |
| `imagePullSecrets` | Image pull secrets | `[]` |
| `server.transport` | `streamableHttp` or `sse`; supergateway mode only | `streamableHttp` |
| `server.port` | Port the container listens on | `8000` |
| `server.healthEndpoint` | Health path supergateway serves; the probes do not follow it | `/health` |
| `server.extraArgs` | Extra supergateway flags | `[]` |
| `replicaCount` | Number of pods | `1` |
| `resources.requests.cpu` | CPU request | `50m` |
| `resources.requests.memory` | Memory request | `128Mi` |
| `resources.limits.memory` | Memory limit | `512Mi` |
| `service.type` | `ClusterIP`, `NodePort` or `LoadBalancer` | `ClusterIP` |
| `service.port` | Service port; forwards to `server.port` | `8000` |
| `extraPorts` | Extra named ports: `name`, `containerPort`, `servicePort` | `[]` |
| `env` | Environment variables, stored in a ConfigMap | `{}` |
| `secrets` | Environment variables, stored in a Secret the chart creates | `{}` |
| `existingSecret` | Name of a Secret to load instead of `secrets` | `""` |
| `startupProbe.httpGet.path` | Startup probe path | `/health` |
| `startupProbe.httpGet.port` | Startup probe port | `http` |
| `startupProbe.failureThreshold` | Failures before the container is restarted | `30` |
| `startupProbe.periodSeconds` | Seconds between checks | `2` |
| `livenessProbe.httpGet.path` | Liveness probe path | `/health` |
| `livenessProbe.httpGet.port` | Liveness probe port | `http` |
| `livenessProbe.periodSeconds` | Seconds between checks | `30` |
| `livenessProbe.timeoutSeconds` | Seconds before a check times out | `2` |
| `livenessProbe.failureThreshold` | Failures before the container is restarted | `3` |
| `readinessProbe.httpGet.path` | Readiness probe path | `/health` |
| `readinessProbe.httpGet.port` | Readiness probe port | `http` |
| `readinessProbe.periodSeconds` | Seconds between checks | `10` |
| `readinessProbe.timeoutSeconds` | Seconds before a check times out | `3` |
| `readinessProbe.failureThreshold` | Failures before the pod stops receiving traffic | `2` |
| `serviceAccount.create` | Create a ServiceAccount | `true` |
| `serviceAccount.name` | ServiceAccount name; generated when empty and `create` is true, otherwise `default` | `""` |
| `serviceAccount.annotations` | ServiceAccount annotations | `{}` |
| `nameOverride` | Replaces the chart name in resource names | `""` |
| `fullnameOverride` | Replaces the whole resource name | `""` |
| `podAnnotations` | Pod annotations | `{}` |
| `podLabels` | Pod labels | `{}` |
| `podSecurityContext.runAsNonRoot` | Require a non-root user | `true` |
| `podSecurityContext.runAsUser` | User ID | `10001` |
| `podSecurityContext.runAsGroup` | Group ID | `10001` |
| `podSecurityContext.seccompProfile.type` | Pod seccomp profile | `RuntimeDefault` |
| `securityContext.allowPrivilegeEscalation` | Allow privilege escalation | `false` |
| `securityContext.readOnlyRootFilesystem` | Read-only root filesystem | `true` |
| `securityContext.capabilities.drop` | Dropped capabilities | `["ALL"]` |
| `securityContext.seccompProfile.type` | Container seccomp profile | `RuntimeDefault` |
| `terminationGracePeriodSeconds` | Seconds the pod has to stop | `15` |
| `nodeSelector` | Node selector | `{}` |
| `tolerations` | Tolerations | `[]` |
| `affinity` | Affinity rules | `{}` |
