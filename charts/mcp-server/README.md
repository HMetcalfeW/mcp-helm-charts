# mcp-server

Runs one [Model Context Protocol](https://modelcontextprotocol.io) (MCP) server on Kubernetes, as a Deployment behind a `ClusterIP` Service. In `supergateway` mode (default), [supergateway](https://github.com/supercorp-ai/supergateway) serves a stdio server over HTTP. In `native` mode, a server that speaks HTTP itself runs directly.

## Install, test, connect

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install fetch mcp-helm-charts/mcp-server --set command="uvx mcp-server-fetch" --wait
helm test fetch --logs
kubectl port-forward svc/fetch-mcp-server 8000:8000
```

Clients connect to `http://localhost:8000/mcp` through the port-forward, or to `http://fetch-mcp-server.<namespace>.svc.cluster.local:8000/mcp` inside the cluster.

`command` is one string, which supergateway runs in a shell. The default image has `uvx` and `npx`; both download the package at run time, so the pod needs network access to the package registry. Pin a version, or you get the newest release. Only `/tmp` is writable, and `HOME` is `/tmp` in this mode; point anything else your server writes there through `env`.

Add supergateway flags with `server.extraArgs`, but use a chart value where one exists. The chart allows for `--stateful`, `--sessionTimeout` and `--streamableHttpPath` there and checks no other flag for duplicates. Set the path with `server.path`, which the notes and `helm test` read. A `--healthEndpoint` flag does not move the readiness probe.

### helm test

| `helmTest.expect` | Passes when |
|-------------------|-------------|
| `tools` (default) | The server answers `server/discover` (MCP 2026-07-28) or, if not, `initialize` (older servers), and `tools/list` returns at least one tool. No tool is called. |
| `unauthorized` | A request without a token is answered 401. For a server that requires one, including supergateway with `SUPERGATEWAY_API_KEY`. Tools are not checked. |

An older server logs one refused request first. Run it once the pod is Ready (`--wait`): the test does not wait for the server. There is no test for the `sse` transport. The chart's [NetworkPolicy](#networkpolicy) admits the test pod; set `helmTest.enabled: false` where another policy or a service mesh blocks it. The test pod runs the supergateway image in native mode too (`helmTest.image`). It uses your `imagePullSecrets`, `nodeSelector` and `tolerations`. It remains after the run and after `helm uninstall`: `kubectl delete pod fetch-mcp-server-test`.

## Native mode

```yaml
# native-values.yaml
mode: native
image: # set both: the default tag belongs to the supergateway image
  repository: registry.example.com/my-mcp-server
  tag: "1.0.0"
nativeCommand: ["python", "-m", "my_mcp_server"] # empty runs the image's ENTRYPOINT
nativeArgs: ["--host", "0.0.0.0", "--port", "8000"]
server:
  healthEndpoint: /healthz # leave out if the server has no HTTP health path
env:
  HOME: /tmp # the chart sets HOME in supergateway mode only
extraPorts: # only for a server with one MCP endpoint per port
  - name: second
    containerPort: 8001
```

Install it with `-f native-values.yaml`. The server must listen on `0.0.0.0` and on `server.port`; the chart does not tell it where to listen. Set `server.path` if it does not serve MCP at `/mcp`. The chart does not check that extra ports are free.

## Credentials

Put `KEY=value` lines in a file you do not commit, create a Secret and name it in `existingSecret`. Each key becomes an environment variable. A Secret from External Secrets Operator or Sealed Secrets works the same way.

```bash
kubectl create secret generic my-server-credentials --from-env-file=credentials.env
helm upgrade --install fetch mcp-helm-charts/mcp-server \
  --set command="uvx mcp-server-fetch" \
  --set existingSecret=my-server-credentials
```

Changing that Secret does not restart the pod: run `kubectl rollout restart deployment/fetch-mcp-server`.

Alternatively, `secrets` makes the chart create the Secret. Keep those values in a file you do not commit; Helm also stores them in its release record. To give a Secret key another name, use `extraEnv` with `valueFrom.secretKeyRef`.

- Never put a credential in `command`, `server.extraArgs`, `nativeCommand`, `nativeArgs`, a literal `value` in `extraEnv`, a probe (`httpHeaders` included) or a `lifecycle` hook: all are readable in the pod spec.
- `secrets` and `existingSecret` together fail to render.
- For the same name, `extraEnv` wins over `extraEnvFrom`, then the Secret, then `env`.
- In supergateway mode, a `HOME` inside `existingSecret` or `extraEnvFrom` has no effect. Set it through `env`, `secrets` or `extraEnv`.

## No authentication

**The chart adds no authentication, and by default the endpoint has none.** Any pod that can reach the Service can call your server's tools, with whatever credentials you gave the server.

- In supergateway mode, a `SUPERGATEWAY_API_KEY` entry in your Secret, a long random string, requires `Authorization: Bearer <key>` from clients. The probes do not need it.
- In native mode, only your server's own authentication protects it.
- Traffic is plain HTTP, and the chart creates no Ingress. Its [NetworkPolicy](#networkpolicy) is off by default. Do not expose the Service outside the cluster without an authenticating TLS proxy.

## NetworkPolicy

With `networkPolicy.enabled: true`, only the `allowFrom` peers reach the server, on `server.port` and the `extraPorts` container ports, and the `helm test` pod on `server.port`. A network plugin that does not enforce NetworkPolicy accepts the object and ignores it. The default peer admits the release's namespace; add a `namespaceSelector` peer for a gateway elsewhere. `allowFrom: []` admits the test pod alone.

Egress stays open until you set `egress`. A stdio server run with `uvx` or `npx` needs its package registry at start. This allows DNS to any destination, and HTTPS to any IPv4 address, private ones included, except 169.254.169.254:

```yaml
networkPolicy:
  enabled: true
  egress:
    - ports:
        - {port: 53, protocol: UDP}
        - {port: 53, protocol: TCP}
    - ports:
        - {port: 443, protocol: TCP}
      to:
        - ipBlock:
            cidr: 0.0.0.0/0
            except: [169.254.169.254/32]
```

## Sessions, replicas and rollout

By default there are no sessions: each request starts its own server process, which stops when the response ends.

- Every request waits for a server to start, and the server keeps nothing between requests.
- With protocol versions before 2026-07-28, the server cannot send requests to the client, and `GET` and `DELETE` on `/mcp` answer 405.
- Memory grows with concurrent requests. Nothing caps it.

`server.stateful: true` gives each client one process for its session (`streamableHttp` only; with `sse`, each connection already has its own):

- An idle session ends after `server.sessionTimeout`. Its requests then get 404, and the client must start a new session.
- Nothing caps the number of sessions. In an earlier test with supergateway 3.4.1, `mcp-server-fetch` fitted two in 1Gi and four in 2Gi, so size `resources.limits.memory`.
- A pod restart ends every session.

`replicaCount` above 1 fails to render with `sse` or sessions, because each client is tied to one pod. Stateless supergateway and native mode may use more; in native mode, check that your server keeps no state in memory. With protocol 2026-07-28, an operation that continues across requests also lives in one pod ([supergateway's README](https://github.com/supercorp-ai/supergateway#readme)), and the chart sets no session affinity, so keep one replica if your clients use these.

Set `strategy.type: Recreate`, if you need it, at the first install. On a release installed with Helm 4, changing to it later fails with `spec.strategy.rollingUpdate: Forbidden`. Patch the Deployment first, then upgrade:

```bash
kubectl patch deployment fetch-mcp-server --type=merge \
  -p '{"spec":{"strategy":{"type":"Recreate","rollingUpdate":null}}}'
```

A `preStop` hook runs within `terminationGracePeriodSeconds`; in supergateway mode, leave more than 5 seconds after it for server processes to stop.

## Probes

| Probe | Default check | Timing |
|-------|---------------|--------|
| startup | TCP on `http` | every 2s, up to 30 failures |
| liveness | TCP on `http` | every 30s |
| readiness | HTTP `GET` of the health path on `http`, or TCP where there is none | every 30s, 15s timeout, 2 failures |

- The health path is `server.healthEndpoint`; when empty, `/health` in supergateway mode and none in native mode.
- In supergateway mode with `server.healthCheck: server` (default), each readiness check starts your server, initializes and pings it, so Ready means it answered. A pod that fails its first check can take another 30 seconds to become Ready.
- Use `server.healthCheck: gateway`, which only says supergateway is up, if your server needs more than 10 seconds to start or starting it has side effects.
- Startup and liveness only check the port, so a slow server check never restarts the pod. Do not point them at the health path.
- A `tcpSocket`, `exec`, `grpc` or `httpGet` set on a probe replaces its check; the first in that order wins. `tcpSocket` and `httpGet` default to port `http`; `grpc` needs a `port` and `exec` a `command`.
- A readiness `httpGet` without a `path` keeps the health path, where there is one. Anywhere else, give a `path`, or Kubernetes requests `/`.
- `null` removes a probe (`readinessProbe: null`). As a dependency, Helm 4.3.2 ignores a `null` in the parent chart's own `values.yaml`; pass it with `-f`.

## Security notes

- In supergateway mode at the default `info` level, requests, responses and `command` are logged in full. Treat `kubectl logs` output as sensitive. `--logLevel` `none` in `server.extraArgs` stops this, but hides errors too.
- By default the container runs as non-root UID and GID 10001, with a read-only root filesystem, no capabilities, no privilege escalation and the `RuntimeDefault` seccomp profile.
- By default the pod mounts no Kubernetes API token and gets no `*_SERVICE_HOST` variables for other Services.
- `/tmp` is an `emptyDir`: in supergateway mode, up to 512Mi of memory that counts against the memory limit; in native mode, up to 128Mi on disk.
- Supergateway rejects request bodies over 4 MB.

## Parameters

An unknown value, such as `comand` or `server.statefull`, fails the install or upgrade. Keys inside free-form values (`env`, `secrets`, `resources`, annotations, labels, probes, security contexts, `extra*` entries other than `extraPorts`, `networkPolicy` peers and egress rules, `strategy`, `lifecycle`, scheduling) are not checked. `global` and `enabled` are accepted for [parent charts](https://helm.sh/docs/chart_template_guide/subcharts_and_globals/) and ignored.

| Parameter | Description | Default |
|-----------|-------------|---------|
| `mode` | `supergateway` or `native` | `supergateway` |
| `command` | Stdio server command; required in supergateway mode | `""` |
| `nativeCommand`, `nativeArgs` | Native mode: an empty `nativeCommand` runs the image's ENTRYPOINT; `nativeArgs` replaces its CMD | `[]` |
| `image.repository` | Image repository | `supercorp/supergateway` |
| `image.tag` | Image tag | `4.5.0-uvx`, pinned by digest |
| `image.digest` | `sha256:` digest; replaces one in `image.tag` | `""` |
| `image.pullPolicy`, `imagePullSecrets` | How the image is pulled | `IfNotPresent`, `[]` |
| `server.transport` | `streamableHttp` or `sse` (supergateway mode) | `streamableHttp` |
| `server.port` | Port the container listens on | `8000` |
| `server.path` | MCP endpoint path, starting with `/`; `sse` always uses `/sse` | `/mcp` |
| `server.healthEndpoint` | Health path, starting with `/`; see [Probes](#probes) | `""` |
| `server.healthCheck` | `server` tests your server; `gateway` tests supergateway only | `server` |
| `server.stateful` | One server process per client session | `false` |
| `server.sessionTimeout` | Idle session lifetime in milliseconds, at least `1000` | `1800000` |
| `server.extraArgs` | Extra supergateway flags | `[]` |
| `helmTest.enabled` | Add the [`helm test`](#helm-test) pod | `true` |
| `helmTest.expect` | `tools` or `unauthorized` | `tools` |
| `helmTest.image.repository`, `.tag` | Image for the test pod; needs `node` | `supercorp/supergateway`, `4.5.0-uvx` pinned by digest |
| `helmTest.image.digest` | As `image.digest`, for the test pod | `""` |
| `replicaCount` | Number of pods | `1` |
| `strategy` | Deployment strategy | `{}` |
| `resources.requests` | CPU and memory requests | `50m`, `512Mi` |
| `resources.limits.memory` | Memory limit | `2Gi` |
| `service.type` | `ClusterIP`, `NodePort` or `LoadBalancer` | `ClusterIP` |
| `service.port` | Service port; forwards to `server.port` | `8000` |
| `service.annotations` | Annotations on the Service | `{}` |
| `service.appProtocol` | `appProtocol` of the `http` port; for agentgateway, `agentgateway.dev/mcp` (streamable HTTP) or `agentgateway.dev/mcp-sse` (SSE) | `""` |
| `service.loadBalancerSourceRanges` | CIDRs allowed to reach a `LoadBalancer`, if the provider enforces it; fails with another type | `[]` |
| `extraPorts` | Extra ports: `name` (unique, not `http`), `containerPort`, `servicePort` (default `containerPort`) | `[]` |
| `networkPolicy.enabled` | Create the [NetworkPolicy](#networkpolicy) | `false` |
| `networkPolicy.allowFrom` | Peers that may connect | `[{podSelector: {}}]` |
| `networkPolicy.egress` | Egress rules; empty leaves egress open | `[]` |
| `env`, `secrets` | String environment variables, in a ConfigMap or a Secret | `{}` |
| `existingSecret` | Secret to load instead of `secrets` | `""` |
| `extraEnv`, `extraEnvFrom` | A container's `env` and `envFrom` entries | `[]` |
| `extraVolumes`, `extraVolumeMounts` | More volumes and mounts; the name `tmp` and path `/tmp` are taken | `[]` |
| `lifecycle` | Container lifecycle hooks | `{}` |
| `startupProbe`, `livenessProbe`, `readinessProbe` | See [Probes](#probes) | |
| `serviceAccount.create`, `.name`, `.annotations` | The pod's ServiceAccount | `true`, `""`, `{}` |
| `serviceAccount.automount` | Mount the API token in the pod | `false` |
| `enableServiceLinks` | Add variables for other Services to the pod | `false` |
| `nameOverride`, `fullnameOverride` | Replace the chart name, or the whole resource name | `""` |
| `podAnnotations`, `podLabels` | Extra pod annotations and labels | `{}` |
| `podSecurityContext`, `securityContext` | See [Security notes](#security-notes) | |
| `terminationGracePeriodSeconds` | Seconds the pod has to stop | `15` |
| `nodeSelector`, `tolerations`, `affinity` | Scheduling | empty |
| `topologySpreadConstraints` | An entry without a `labelSelector` gets the chart's selector labels | `[]` |
| `priorityClassName` | PriorityClass of the server pod | `""` |

## Upgrading

Pass your values file or use `--reset-then-reuse-values` (Helm 3.14 or newer). Do not use `--reuse-values`: it keeps the old release's values and does not pick up new defaults (from 0.3.x, that keeps the 3.4.1 image, which never stops its `streamableHttp` server processes). With `env`, or with `secrets` and no `existingSecret`, the pod restarts when the chart version changes. Changing `nameOverride` changes the Deployment's immutable selector: the upgrade fails, or resources are replaced under new names.

### From 0.3.x

- With `sse`, each connection now gets its own server process and sees only its own replies; 3.4.1 shared one process and sent every reply to every connected client. State in the server's memory no longer survives a reconnect. A server that exits no longer restarts the pod.
- Unknown values now fail. Fix or remove each key named, including your own top-level keys such as YAML anchors; `--reset-then-reuse-values` carries them over, so use a corrected values file.
- Remove `image.tag: 3.4.1-uvx` if you set it: it keeps the process leak and ignores `server.healthCheck`.
- `env.HOME: /tmp` and `--stateful --sessionTimeout` in `server.extraArgs` still work and are not doubled. Remove them unless you want sessions.
- Move a `--streamableHttpPath` in `server.extraArgs` to `server.path`.
- Readiness now starts your server and waits up to 10 seconds. For a slower one, set `server.healthCheck: gateway`, or the pod never becomes Ready.
- Remove `readinessProbe` timings set for 0.3.x: a `timeoutSeconds` below 10 cuts the check short.
- Supergateway mode sets `HOME=/tmp`, replacing one from a custom image or `existingSecret`. Set `env.HOME` to keep another.
- Startup and liveness now check the port instead of `/health`; only readiness requests the health path.
- Native mode has no health path by default: set `server.healthEndpoint: /health` to keep an HTTP readiness check.
- `server.healthEndpoint` now moves the readiness probe too, and must start with `/`.
- A probe handler you set now replaces the check. Remove probes copied from 0.3.x's `values.yaml`: a startup or liveness `/health` check starts your server and restarts the pod if that takes more than a second or two.
- Give an `httpGet` on startup or liveness (or on native readiness with no health path) its `path`, or Kubernetes requests `/`.
- `secrets` with `existingSecret`, an extra port named `http`, or a repeated extra port name now fails to render.
- Memory request rises from 128Mi to 512Mi and limit from 512Mi to 2Gi. Quotas and small nodes may reject the new request. If you set a limit below 512Mi, lower the request too.
- A server that calls the Kubernetes API needs `serviceAccount.automount: true`; one that reads `*_SERVICE_HOST` variables needs `enableServiceLinks: true`.
- `replicaCount` above 1 with `sse` or sessions now fails to render.
- The `app.kubernetes.io/version` label changes from `latest` to `4.5.0`. It is not in the selector.
