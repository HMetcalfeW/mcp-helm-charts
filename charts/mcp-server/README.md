# mcp-server

A Helm chart that runs one [Model Context Protocol](https://modelcontextprotocol.io) (MCP) server on Kubernetes, as a Deployment behind a `ClusterIP` Service. It has two modes:

- **`supergateway`** (default): your server speaks MCP over stdio, and [supergateway](https://github.com/supercorp-ai/supergateway) serves it over HTTP.
- **`native`**: your server speaks HTTP itself, and the chart runs it directly.

## Install

Set `command` to the line that starts your stdio server. The chart's defaults cover the rest.

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install fetch mcp-helm-charts/mcp-server --set command="uvx mcp-server-fetch"
```

This page describes chart 0.5.0. `helm search repo mcp-server` shows which version the repository serves. If it is older, clone this repository and install `./charts/mcp-server` instead.

Inside the cluster, clients connect to `http://fetch-mcp-server.<namespace>.svc.cluster.local:8000/mcp`. To try it from your machine, run the command below, make a real tool call, and read `kubectl logs deployment/fetch-mcp-server`.

```bash
kubectl port-forward svc/fetch-mcp-server 8000:8000
```

## Test an install

```bash
helm test fetch --logs
```

Add `-n <namespace>` if the release is not in your current one. Run it once the pod is Ready, or install with `--wait`: the test does not wait for the server.

It starts a pod that sends MCP requests to the Service at `server.path`, and fails if the answer is not the expected one:

- `helmTest.expect: tools` (default): `initialize`, then `tools/list`, which must list at least one tool. No tool is called.
- `helmTest.expect: unauthorized`: a request without a token must be answered 401. Use it for a server that requires one, including supergateway with `SUPERGATEWAY_API_KEY`. It does not check the tools.

There is no test for the `sse` transport. Set `helmTest.enabled: false` where a NetworkPolicy or a service mesh blocks traffic from another pod to the Service.

The test pod runs the default supergateway image in both modes, with your `imagePullSecrets`, `nodeSelector` and `tolerations`. It stays after the run until the next `helm test`, and `helm uninstall` leaves it: delete it with `kubectl delete pod fetch-mcp-server-test`. With sessions, the test closes its session with `DELETE` before it exits, and supergateway then stops that session's server process. A server may refuse the `DELETE`, which does not change the result.

## No authentication

**The chart adds no authentication, and by default the endpoint has none.** Any pod that can reach the Service can call your server's tools, with whatever credentials you gave the server.

- In supergateway mode, you can require a key. Put a `SUPERGATEWAY_API_KEY` entry, holding a long random string, in your [Secret](#environment-variables-and-secrets). Clients then send `Authorization: Bearer <key>`. The probes do not need it. The traffic is still plain HTTP.
- In native mode, only your server's own authentication protects it.

The chart creates no NetworkPolicy and no Ingress. Limit who can reach the Service with your own NetworkPolicy. Do not expose it outside the cluster without an authenticating proxy that uses TLS.

## Supergateway mode

`command` is required. It is one string, which supergateway runs in a shell. The default image has both `uvx` and `npx`. Add supergateway flags with `server.extraArgs`:

```yaml
# fetch-values.yaml
command: "uvx mcp-server-fetch"
server:
  extraArgs:
    - --logLevel
    - none
```

```bash
helm install fetch mcp-helm-charts/mcp-server -f fetch-values.yaml
```

Where the chart has a value for a setting, use the value, not the flag. The chart allows for `--stateful`, `--sessionTimeout` and `--streamableHttpPath` in `server.extraArgs`, but it does not check other flags for duplicates. Set the path with `server.path`, not `--streamableHttpPath`: the notes and `helm test` only know `server.path`. A `--healthEndpoint` there adds a path that supergateway serves; the readiness probe still requests `server.healthEndpoint`.

`server.transport` is `streamableHttp` (path `server.path`, default `/mcp`) or `sse` (path `/sse`, whatever `server.path` says).

- `uvx` and `npx` download the package when they run it, so the pod needs network access to the package registry. A package name without a version gets the newest release.
- `/tmp` is the only writable path, so the chart sets `HOME=/tmp`. If your server writes somewhere else, point it at `/tmp` through `env`.

## Sessions

By default there are no sessions: each request starts its own server process, which stops when the response ends. To give each client one process for its whole session, set `server.stateful`:

```yaml
# sessions-values.yaml
command: "uvx mcp-server-fetch"
server:
  stateful: true
  sessionTimeout: 300000
```

Without sessions:

- Every request waits for a server to start.
- The server keeps nothing between requests.
- With protocol versions before 2026-07-28, the server cannot send requests to the client, for example to ask the user a question. `GET` and `DELETE` on `/mcp` answer 405.
- Memory grows with the number of requests running at the same time. Nothing caps it.

With sessions:

- An idle session ends after `server.sessionTimeout` milliseconds (default 30 minutes). Requests for it then get HTTP 404, and the client must start a new session.
- Every open session holds its own server process, and nothing caps the number of sessions. In an earlier test with supergateway 3.4.1, `mcp-server-fetch` fitted two sessions in 1Gi and four in 2Gi. Set `resources.limits.memory` for your server and your number of clients.
- A pod restart ends every session.

Sessions apply to `streamableHttp` only. With `sse`, each connection already has its own server process.

## Replicas

Keep `replicaCount` at `1` with `sse` or with sessions. A connection or session lives in one pod's memory, so the chart refuses to render with more.

Stateless supergateway and native mode may use more. One limit applies: with protocol 2026-07-28, an operation that continues across requests also lives in one pod's memory, so the client must reach the same pod again ([supergateway's README](https://github.com/supercorp-ai/supergateway#readme)). The chart sets no session affinity. If your clients use such operations, keep one replica. In native mode, check that your server keeps no state in memory.

## Probes

| Probe | Default check | Every |
|-------|---------------|-------|
| startup | TCP on `http` | 2s, up to 30 failures |
| liveness | TCP on `http` | 30s |
| readiness | HTTP `GET` of the health path on `http`, or TCP where there is none | 30s, 15s timeout, 2 failures |

The health path is `server.healthEndpoint`. When that is empty (the default), it is `/health` in supergateway mode, and native mode has none.

In supergateway mode, keep `server.healthCheck: server` (the default) to have the health path test your server: supergateway starts it, initializes and pings it, then stops it. So a Ready pod means the server started and answered. This costs one server start every 30 seconds in each pod. A pod that fails its first check can take another 30 seconds to become Ready.

Set `server.healthCheck: gateway` if your server needs more than 10 seconds to start, or if starting it does something you do not want repeated. The health path then only says that supergateway is up.

Startup and liveness only check the port, so a slow or failing server check never restarts the pod. Keep it that way: do not point them at the health path.

**Different health path.** Set `server.healthEndpoint`. The readiness probe follows it, and so does supergateway:

```yaml
# healthz-values.yaml
command: "uvx mcp-server-fetch"
server:
  healthEndpoint: /healthz
```

**Different handler.** Set `tcpSocket`, `exec`, `grpc` or `httpGet` on a probe and it replaces the default check. If a probe holds more than one, the first in that order wins. A `tcpSocket` or `httpGet` without a `port` uses `http`; `grpc` needs a `port` and `exec` a `command`. A readiness `httpGet` without a `path` keeps the health path, where there is one. Anywhere else, give it a `path`, or Kubernetes requests `/`.

```yaml
# liveness-values.yaml
mode: native
image:
  repository: registry.example.com/my-mcp-server
  tag: "1.0.0"
livenessProbe:
  httpGet:
    path: /livez
```

**No probe.** Set it to `null`, for example `readinessProbe: null`. If you use the chart as a dependency, Helm 4.3.2 ignores this `null` in the parent chart's own `values.yaml`, so pass it in a values file with `-f`.

## Native mode

Set `mode: native` and your image. Set both `image.repository` and `image.tag`: the default tag belongs to the supergateway image. `nativeCommand` becomes the container's `command` and `nativeArgs` its `args`. Leave `nativeCommand` empty to run the image's own `ENTRYPOINT`.

Make your server listen on `0.0.0.0` and on `server.port`; the chart does not tell it where to listen. Set `server.path` if it does not serve MCP at `/mcp`, so the notes and `helm test` use the right address. The probes only check the port. If your server has an HTTP health path, set `server.healthEndpoint`, and readiness requests it:

```yaml
# native-values.yaml
mode: native
image:
  repository: registry.example.com/my-mcp-server
  tag: "1.0.0"
nativeCommand:
  - python
  - -m
nativeArgs: ["my_mcp_server", "--host", "0.0.0.0", "--port", "8000"]
server:
  healthEndpoint: /healthz
env:
  HOME: /tmp
```

The chart does not set `HOME` in this mode; the example sets it for a server that writes to its home directory.

A server with several MCP endpoints, one per port, lists the extra ones in `extraPorts`, for example `[{name: second, containerPort: 8001}]`. Each entry adds a container port and a Service port (`servicePort`, default `containerPort`). Each needs its own name, not `http`, or the render fails. Give each a free port; the chart does not check this.

## Environment variables and secrets

`env` holds settings that are not sensitive. The chart puts them in a ConfigMap. Values must be strings, so quote numbers and booleans.

For credentials, create a Secret yourself, or with a tool such as External Secrets Operator or Sealed Secrets. Each key becomes an environment variable. For example, put `API_TOKEN=...` lines in a local file that you do not commit:

```bash
kubectl create secret generic my-server-credentials --from-env-file=credentials.env
helm install fetch mcp-helm-charts/mcp-server \
  --set command="uvx mcp-server-fetch" \
  --set existingSecret=my-server-credentials
```

The pod does not restart when you change this Secret. Run `kubectl rollout restart deployment/fetch-mcp-server`.

The chart can create the Secret instead. Put the values in a file that you do not commit. Helm also stores them in its release record.

```yaml
# secret-values.yaml
command: "uvx mcp-server-fetch"
env:
  LOG_LEVEL: info
secrets:
  API_TOKEN: "replace-me"
```

- Set `secrets` or `existingSecret`, not both: the chart refuses to render with both.
- If the same key is in `env` and in the Secret, the Secret wins.
- In supergateway mode, change `HOME` through `env`, `secrets` or `extraEnv`. A `HOME` inside `existingSecret` or `extraEnvFrom` has no effect: the chart cannot see it and sets `/tmp`.

## Extra environment and volumes

`extraEnv` and `extraEnvFrom` take the entries of a container's `env` and `envFrom`. Use `extraEnv`, for example, when your server wants a variable name that differs from the Secret's key:

```yaml
# renamed-key-values.yaml
command: "uvx mcp-server-fetch"
extraEnv:
  - name: API_TOKEN
    valueFrom:
      secretKeyRef:
        name: my-server-credentials
        key: token
```

For the same name, `extraEnv` wins over `extraEnvFrom`, which wins over the Secret, which wins over `env`.

`extraVolumes` and `extraVolumeMounts` take the pod's `volumes` and the container's `volumeMounts`. The volume name `tmp` and the mount path `/tmp` belong to the chart.

```yaml
# volume-values.yaml
command: "uvx mcp-server-fetch"
extraVolumes:
  - name: config
    configMap:
      name: my-server-config
extraVolumeMounts:
  - name: config
    mountPath: /etc/my-server
    readOnly: true
```

## Service and rollout

`service.annotations` go on the Service, for example to configure a cloud load balancer. `service.loadBalancerSourceRanges` limits the addresses that reach a `LoadBalancer`, if your cloud provider enforces it; it fails to render with another `service.type`. See [No authentication](#no-authentication) before you expose the Service.

`strategy` is the Deployment's strategy, and `lifecycle` holds the container's hooks. A `preStop` hook runs within `terminationGracePeriodSeconds`. In supergateway mode, leave more than 5 seconds after the hook: supergateway gives a server process that long to stop.

If you need `strategy.type: Recreate`, set it at the first install. On a release first installed with Helm 4, a later change to it is likely to be rejected (not tested on a cluster); uninstalling and installing again avoids that.

## Security

- **MCP traffic reaches the pod logs.** In supergateway mode, at the default `info` level, requests, responses and `command` are logged in full. Treat `kubectl logs` output as sensitive. `--logLevel` `none` in `server.extraArgs` stops this, but hides errors too.
- Never put a credential in a command or argument (`command`, `server.extraArgs`, `nativeCommand`, `nativeArgs`), a literal `value` in `extraEnv`, a probe (its `httpGet.httpHeaders` included) or a `lifecycle` hook: all are readable in the pod spec. For credentials use `secrets`, `existingSecret`, or `extraEnv` with `valueFrom.secretKeyRef`.
- Supergateway rejects request bodies over 4 MB.
- The pod does not mount a Kubernetes API token, and Kubernetes adds no `*_SERVICE_HOST` variables for other Services.
- The container runs as non-root UID and GID 10001, with a read-only root filesystem, no capabilities, no privilege escalation and the `RuntimeDefault` seccomp profile.
- `/tmp` is an `emptyDir`. In supergateway mode it is held in memory, up to 512Mi, and counts against the memory limit. In native mode it is on disk, up to 128Mi.

## Parameters

A value the chart does not know, such as `comand` or `server.statefull`, fails the install or upgrade. The chart does not check the keys inside `env`, `secrets`, `resources`, annotations, labels, the probes, the security contexts, `extraEnv`, `extraEnvFrom`, `extraVolumes`, `extraVolumeMounts`, `strategy`, `lifecycle`, `nodeSelector`, `tolerations` or `affinity`, so check your spelling there. `global` and `enabled` are accepted for [parent charts](https://helm.sh/docs/chart_template_guide/subcharts_and_globals/) and ignored by this chart.

| Parameter | Description | Default |
|-----------|-------------|---------|
| `mode` | `supergateway` or `native` | `supergateway` |
| `command` | Stdio server command; required in supergateway mode | `""` |
| `nativeCommand`, `nativeArgs` | Container command and args in native mode; empty keeps the image's own | `[]` |
| `image.repository` | Image repository | `supercorp/supergateway` |
| `image.tag` | Image tag | `4.5.0-uvx`, pinned by digest |
| `image.pullPolicy`, `imagePullSecrets` | How the image is pulled | `IfNotPresent`, `[]` |
| `server.transport` | `streamableHttp` or `sse` | `streamableHttp` |
| `server.port` | Port the container listens on | `8000` |
| `server.path` | MCP endpoint path, starting with `/`; ignored with `sse` | `/mcp` |
| `server.healthEndpoint` | Health path, starting with `/`; see [Probes](#probes) | `""` |
| `server.healthCheck` | `server` tests your server; `gateway` tests supergateway only | `server` |
| `server.stateful` | One server process per client session | `false` |
| `server.sessionTimeout` | Idle session lifetime in milliseconds, at least `1000` | `1800000` |
| `server.extraArgs` | Extra supergateway flags | `[]` |
| `helmTest.enabled` | Add the [`helm test`](#test-an-install) pod | `true` |
| `helmTest.expect` | `tools` or `unauthorized` | `tools` |
| `helmTest.image.repository`, `.tag` | Image for the test pod; needs `node` | `supercorp/supergateway`, `4.5.0-uvx` pinned by digest |
| `replicaCount` | Number of pods | `1` |
| `strategy` | Deployment strategy | `{}` |
| `resources.requests` | CPU and memory requests | `50m`, `512Mi` |
| `resources.limits.memory` | Memory limit | `2Gi` |
| `service.type` | `ClusterIP`, `NodePort` or `LoadBalancer` | `ClusterIP` |
| `service.port` | Service port; forwards to `server.port` | `8000` |
| `service.annotations` | Annotations on the Service | `{}` |
| `service.loadBalancerSourceRanges` | CIDRs allowed to reach a `LoadBalancer` | `[]` |
| `extraPorts` | Extra ports: `name`, `containerPort`, `servicePort` | `[]` |
| `env`, `secrets` | Environment variables, in a ConfigMap or a Secret | `{}` |
| `existingSecret` | Secret to load instead of `secrets` | `""` |
| `extraEnv`, `extraEnvFrom` | See [Extra environment and volumes](#extra-environment-and-volumes) | `[]` |
| `extraVolumes`, `extraVolumeMounts` | More volumes and mounts | `[]` |
| `lifecycle` | Container lifecycle hooks | `{}` |
| `startupProbe`, `livenessProbe`, `readinessProbe` | See [Probes](#probes) | |
| `serviceAccount.create`, `.name`, `.annotations` | The pod's ServiceAccount | `true`, `""`, `{}` |
| `serviceAccount.automount` | Mount the API token in the pod | `false` |
| `enableServiceLinks` | Add variables for other Services to the pod | `false` |
| `nameOverride`, `fullnameOverride` | Replace the chart name, or the whole resource name | `""` |
| `podAnnotations`, `podLabels` | Extra pod annotations and labels | `{}` |
| `podSecurityContext`, `securityContext` | See [Security](#security) | |
| `terminationGracePeriodSeconds` | Seconds the pod has to stop | `15` |
| `nodeSelector`, `tolerations`, `affinity` | Scheduling | empty |

## Upgrading from 0.3.x

Upgrade with your values file, or with `--reset-then-reuse-values` (Helm 3.14 or newer). Do not use `--reuse-values`: it keeps the old defaults, including the 3.4.1 image, which never stops its `streamableHttp` server processes.

Before you upgrade, check these:

- **Unknown values.** A misspelled or unknown value, which 0.3.x ignored, now fails the upgrade. Correct or remove each key the error names, including top-level keys you added for your own use, such as YAML anchors. `--reset-then-reuse-values` carries such a key over, so upgrade with your corrected values file instead.
- **Image pin.** If you set `image.tag: 3.4.1-uvx`, remove it. The pod would start, but keep that process leak and ignore `server.healthCheck`.
- **Old workarounds.** `env.HOME: /tmp` and `--stateful --sessionTimeout` in `server.extraArgs` still work and are not doubled. Remove them unless you want sessions.
- **Path.** If `server.extraArgs` has `--streamableHttpPath`, move the path to `server.path`.
- **Slow servers.** Readiness now starts your server and waits up to 10 seconds for its answer; 0.3.x never checked it. If yours takes longer to start, set `server.healthCheck: gateway`, or the pod never becomes Ready. Remove any `readinessProbe` timings you set for 0.3.x: a `timeoutSeconds` below 10 cuts the check short.
- **Home directory.** In supergateway mode the chart sets `HOME=/tmp`, which replaces the one in a custom image or in `existingSecret`. Set `env.HOME` to keep another.
- **Probes.** 0.3.x requested `/health` with all three probes. Now startup and liveness check the port, and readiness requests the [health path](#probes). In native mode there is none by default, so set `server.healthEndpoint: /health` to keep an HTTP readiness check. A `server.healthEndpoint` you already set now moves the readiness probe too, and must start with `/`. A handler you set now replaces the check on any probe, so remove probes copied from 0.3.x's `values.yaml`: a startup or liveness check of `/health` starts your server, and restarts the pod if that takes more than a second or two. Give an `httpGet` you keep on the startup or liveness probe its `path`, or Kubernetes requests `/`; the same goes for readiness in native mode without a health path.
- **Conflicting values.** Setting both `secrets` and `existingSecret`, naming an extra port `http`, or using one extra port name twice now fails to render.
- **Memory.** The request rises from 128Mi to 512Mi and the limit from 512Mi to 2Gi. Quotas and small nodes may reject this. If you set a limit below 512Mi, lower `resources.requests.memory` too.
- **Kubernetes API.** A server that calls it needs `serviceAccount.automount: true`. A server that reads `*_SERVICE_HOST` variables for other Services needs `enableServiceLinks: true`.
- **Replicas.** `replicaCount` above 1 with `sse` or sessions now fails to render.
- **Labels.** `app.kubernetes.io/version` changes from `latest` to `4.5.0`. It is not in the selector.

On any upgrade, with `env`, or with `secrets` and no `existingSecret`, the pod restarts when the chart version changes. Changing `nameOverride` on a release changes the Deployment's selector, which cannot be changed: the upgrade fails, or resources are replaced under new names.

From an unreleased 0.4.x checkout, the same applies. In addition, an `httpGet`, `exec` or `grpc` on the startup or liveness probe, which 0.4.x ignored unless `tcpSocket` was `null`, now applies.
