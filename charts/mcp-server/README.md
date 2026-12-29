# mcp-server

[![Vulnerabilities in the mcp-server image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/mcp-server.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/mcp-server.md)

Runs one [Model Context Protocol](https://modelcontextprotocol.io) (MCP) server on Kubernetes, as a Deployment behind a `ClusterIP` Service. In `supergateway` mode (default), [supergateway](https://github.com/supercorp-ai/supergateway) serves a stdio server over HTTP. In `native` mode, a server that speaks HTTP itself runs directly.

## Install, test, connect

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install fetch mcp-helm-charts/mcp-server --set command="uvx mcp-server-fetch" --wait
helm test fetch --logs
kubectl port-forward svc/fetch-mcp-server 8000:8000
```

To verify the chart signature before installing, follow the [Helm provenance instructions](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.9.0/README.md#helm-provenance).

Clients connect to `http://localhost:8000/mcp` through the port-forward, or to `http://fetch-mcp-server.<namespace>.svc.cluster.local:8000/mcp` inside the cluster.

`command` is one string, which supergateway runs in a shell. The default image has `uvx` and `npx`; both download the package at run time, so the pod needs network access to the package registry. Pin a version, or you get the newest release. Only `/tmp` is writable, and `HOME` is `/tmp` in this mode; point anything else your server writes there through `env`.

Add supergateway flags with `server.extraArgs`, but use a chart value where one exists. The chart allows for `--stateful`, `--sessionTimeout` and `--streamableHttpPath` there and checks no other flag for duplicates. Set the path with `server.path`, which the notes and `helm test` read. A `--healthEndpoint` flag does not move the readiness probe.

### helm test

| `helmTest.expect` | Passes when |
|-------------------|-------------|
| `tools` (default) | `initialize` succeeds, or the server speaks only MCP 2026-07-28, and `tools/list` returns at least one tool. No tool is called. |
| `unauthorized` | A request without a token is answered 401. For a server that requires one, including supergateway with `SUPERGATEWAY_API_KEY`. Tools are not checked. |

Run it once the pod is Ready (`--wait`): the test does not wait for the server, beyond retrying connections: the first one for 10 seconds while it is refused, and any of them for about 30 seconds while it times out. When a connection takes more than one attempt, the pass line names the attempt that got through. Right after an upgrade, the test can still fail while the old pod is stopping, for example when that pod opened the session: run it again then. There is no test for the `sse` transport. The chart's [NetworkPolicy](#networkpolicy) admits the test pod; set `helmTest.enabled: false` where another policy or a service mesh blocks it. In both modes the test pod runs `helmTest.image`, by default this repository's [Node.js image](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/images/README.md), which has no shell or npm; a private registry mirror set with `global.imageRegistry` or `helmTest.image.registry` needs it too. The pod uses your pull secrets, `nodeSelector`, `tolerations` and `runtimeClassName`. It remains after the run and after `helm uninstall`: `kubectl delete pod fetch-mcp-server-test`.

## Presets

A preset is a values file in the chart, `presets/<name>.yaml`, that runs one published server from an image pinned by digest. Install one by its URL at the release tag:

```bash
helm install github mcp-helm-charts/mcp-server --version 0.9.0 --wait \
  -f https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/mcp-server-0.9.0/charts/mcp-server/presets/github.yaml
helm test github --logs
```

| Preset | Server | `helm test` proves |
|--------|--------|--------------------|
| `github` | GitHub; each client sends its own token | a request without a token is answered 401; tools are not checked |
| `perses` | Perses, read-only; set `env.PERMCP_PERSES_SERVER_URL` | it lists tools, with no Perses server needed |
| `toolbox` | MCP Toolbox on a scratch SQLite database; anyone who reaches it can run any SQL | it lists tools |

Each file's header names its other settings and Secret keys. Add your own with a second `-f`, which wins, and pass both again on upgrade. To read or copy the files, run `helm pull mcp-helm-charts/mcp-server --version 0.9.0 --untar`.

Each of these servers also has a chart of its own, [`github-mcp`](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/github-mcp), [`perses-mcp`](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/perses-mcp) and [`toolbox-mcp`](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/toolbox-mcp), whose defaults are the preset's values. They need no `-f` URL.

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

- Never put a credential in `command`, `server.extraArgs`, `nativeCommand`, `nativeArgs`, a literal `value` in `extraEnv`, `initContainers` or `extraContainers`, a probe (`httpHeaders` included) or a `lifecycle` hook: all are readable in the pod spec.
- `secrets` and `existingSecret` together fail to render.
- For the same name, `extraEnv` wins over `extraEnvFrom`, then the Secret, then `env`.
- In supergateway mode, a `HOME` inside `existingSecret` or `extraEnvFrom` has no effect. Set it through `env`, `secrets` or `extraEnv`.

## Config files and storage

```yaml
# data-values.yaml
command: "uvx mcp-server-fetch"
config:
  files: # read-only in /config
    server.yaml: |
      greeting: hello
persistence:
  enabled: true # a 1Gi claim on /data
env:
  UV_CACHE_DIR: /data/uv # uvx downloads survive restarts
  npm_config_cache: /data/npm # npx downloads too
```

- `config.files` go into a ConfigMap, so no credentials. A change to a file rolls the pod.
- They mount as a read-only folder that hides what the image has at `config.mountPath`. For one file beside the image's own, use `extraVolumes` with a `subPath` mount.
- `persistence` needs no other setting: the chart creates the claim `<fullname>-data` and adds an `fsGroup` so UID 10001 can write, unless you set one or clear the user and group IDs.
- Without `ReadWriteMany`, the chart uses `strategy.type: Recreate`, so an upgrade stops the old pod first, and more than one replica, autoscaling or another strategy fails. On Helm 4, a release from 0.6.0 or older needs [two upgrades](#rollout) to turn it on.
- The claim stays after `helm uninstall`. A new install with the same release name and namespace adopts it; any other needs `persistence.existingClaim`.
- `kubectl delete pvc fetch-mcp-server-data` removes it. To let Helm delete it instead, set the annotation `helm.sh/resource-policy: ""` under `persistence.annotations`; any other value still keeps it.
- The volumes are named `config` and `data`: do not reuse the names in `extraVolumes`.

## No authentication

**The chart adds no authentication, and by default the endpoint has none.** Any pod that can reach the Service can call your server's tools, with whatever credentials you gave the server.

- In supergateway mode, a `SUPERGATEWAY_API_KEY` entry in your Secret, a long random string, requires `Authorization: Bearer <key>` from clients. The probes do not need it.
- In native mode, only your server's own authentication protects it.
- Traffic is plain HTTP, the chart creates no Ingress, and its [NetworkPolicy](#networkpolicy) and [HTTPRoute](#gateway-api) are off by default. Do not expose the server outside the cluster without authentication and TLS in front of it.

## NetworkPolicy

With `networkPolicy.enabled: true`, only the `allowFrom` peers reach the server, on `server.port` and the `extraPorts` container ports, and the `helm test` pod on `server.port`. A network plugin that does not enforce NetworkPolicy accepts the object and ignores it. The default peer admits the release's namespace; add a `namespaceSelector` peer for a gateway elsewhere. `allowFrom: []` admits the test pod alone.

Egress stays open until you set `egress`. A stdio server run with `uvx` or `npx` needs its package registry at start. This allows DNS to any destination, and HTTPS to any IPv4 address, private ones included, except 169.254.169.254:

```yaml
networkPolicy:
  enabled: true
  egress:
    - ports: [{port: 53, protocol: UDP}, {port: 53, protocol: TCP}]
    - ports: [{port: 443, protocol: TCP}]
      to: [{ipBlock: {cidr: 0.0.0.0/0, except: [169.254.169.254/32]}}]
```

## Gateway API

With the Gateway API CRDs installed (the standard channel is enough), add to your values:

```yaml
httpRoute:
  enabled: true
  parentRefs:
    - name: my-gateway
      namespace: gateway-system
  hostnames: [mcp.example.com]
```

- The route has one rule, to the chart's Service on `service.port`, for every path unless you set `matches`. The API refuses a `RequestRedirect` filter, because the rule always has a backend.
- A Gateway in another namespace must allow your namespace in its listener's `allowedRoutes`; by default it takes routes from its own only.

With the [NetworkPolicy](#networkpolicy) on, admit the gateway's namespace:

```yaml
networkPolicy:
  enabled: true
  allowFrom: # the release's namespace, then the gateway's
    - {podSelector: {}}
    - {namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: gateway-system}}}
```

### agentgateway

[agentgateway](https://agentgateway.dev/docs/kubernetes/latest/documentation/mcp/dynamic-mcp/) v1.8.1 speaks MCP to a Service that an `AgentgatewayBackend` selects by label and whose port says so. Leave `httpRoute` off: this route points at the backend, not at the Service.

```yaml
# agentgateway.yaml
apiVersion: agentgateway.dev/v1alpha1
kind: AgentgatewayBackend
metadata: {name: fetch-mcp}
spec:
  mcp:
    targets:
      - name: fetch
        selector:
          services:
            matchLabels: {app.kubernetes.io/name: mcp-server, app.kubernetes.io/instance: fetch} # fetch: the release
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: fetch-mcp}
spec:
  parentRefs:
    - {name: agentgateway-proxy, namespace: agentgateway-system} # the Gateway of agentgateway's install guide
  rules:
    - matches: [{path: {type: PathPrefix, value: /mcp}}]
      backendRefs: [{group: agentgateway.dev, kind: AgentgatewayBackend, name: fetch-mcp}]
```

```bash
# with the sse transport, the appProtocol is agentgateway.dev/mcp-sse
helm upgrade --install fetch mcp-helm-charts/mcp-server --wait \
  --set command="uvx mcp-server-fetch" \
  --set service.appProtocol=agentgateway.dev/mcp
kubectl apply -f agentgateway.yaml # in the release's namespace
```

Clients connect to `/mcp` on the Gateway. For a `server.path` other than `/mcp`, put it in `service.annotations` as `agentgateway.dev/mcp-path`. A [NetworkPolicy](#networkpolicy) must admit `agentgateway-system`. The gateway picks the pod itself, so keep one replica of a stateful or `sse` server.

## Sessions, replicas and rollout

By default there are no sessions: each request starts its own server process, which stops when the response ends.

- Every request waits for a server to start, and the server keeps nothing between requests. Memory grows with concurrent requests. Nothing caps it.
- With protocol versions before 2026-07-28, the server cannot send requests to the client, and `GET` and `DELETE` on `/mcp` answer 405.

`server.stateful: true` gives each client one process for its session (`streamableHttp` only; with `sse`, each connection already has its own):

- An idle session ends after `server.sessionTimeout`. Its requests then get 404, and the client must start a new session.
- Nothing caps the number of sessions. In an earlier test with supergateway 3.4.1, `mcp-server-fetch` fitted two in 1Gi and four in 2Gi, so size `resources.limits.memory`.
- A pod restart ends every session.

### Several replicas

Stateless supergateway and native mode take any `replicaCount`; in native mode, check that your server keeps no state in memory. With `sse` or sessions, more than one replica needs `ClientIP` affinity:

```yaml
command: "uvx mcp-server-fetch"
server: {stateful: true}
replicaCount: 2
service: {sessionAffinity: ClientIP}
```

- Clients behind one gateway share its address, so they share one pod.
- Traffic that skips the Service's cluster IP ignores affinity, so `httpRoute` fails to render with this.
- In stateful mode, a `server.sessionTimeout` above 3 hours raises the affinity timeout with it, to at most 24. `--sessionTimeout` in `server.extraArgs` does not.
- With protocol 2026-07-28, an operation that continues across requests also lives in one pod ([supergateway's README](https://github.com/supercorp-ai/supergateway#readme)), even without sessions: set `ClientIP` if your clients use these.

### Autoscaling and disruption budget

```yaml
command: "uvx mcp-server-fetch"
resources: {requests: {cpu: 500m}} # the target is a share of this; at the default 50m, readiness checks alone scale an idle server out
autoscaling: {enabled: true} # 1 to 3 pods at 80% CPU
podDisruptionBudget: {enabled: true} # maxUnavailable: 1
```

- Autoscaling needs metrics-server, and replaces `replicaCount`.
- Enabling it on a running release drops the Deployment to one pod until the autoscaler restores `minReplicas`.
- Each target needs a request or a limit for that resource on the server, every extra container and every native sidecar.
- It fails to render with `sse` or sessions. A stateful native server is not detected: do not autoscale one.
- A `podDisruptionBudget.minAvailable` that leaves no pod to evict fails, with a percentage rounded up. `100%` and `maxUnavailable: 0` are allowed and mean no evictions.

### Rollout

`strategy.type: Recreate` and `persistence` can be turned on in any upgrade, except that on Helm 4 a release last deployed by 0.6.0 or older must first be upgraded to 0.7.0 without them. In one step it fails with `spec.strategy.rollingUpdate: Forbidden`, and the running pod stays.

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
- An init or extra container without a `securityContext` key gets the chart's. One with its own is rendered as written.
- `image.registry` and `global.imageRegistry` do not change the images of those containers: write the full reference.
- `/tmp` is an `emptyDir`: in supergateway mode, up to 512Mi of memory that counts against the memory limit; in native mode, up to 128Mi on disk.
- Supergateway rejects request bodies over 4 MB.

## Parameters

An unknown value, such as `comand` or `server.statefull`, fails the install or upgrade. Keys inside free-form values (`env`, `secrets`, `resources`, annotations, labels, probes, security contexts, `strategy`, `lifecycle`, scheduling, `dnsConfig`, `autoscaling.behavior` and Kubernetes objects in lists) are not checked. `enabled` and other `global` keys are accepted for [parent charts](https://helm.sh/docs/chart_template_guide/subcharts_and_globals/) and ignored, as is `mcp-common`, where Helm puts the values of the [library chart](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/mcp-common) this chart is built on.

| Parameter | Description | Default |
|-----------|-------------|---------|
| `mode` | `supergateway` or `native` | `supergateway` |
| `command` | Stdio server command; required in supergateway mode | `""` |
| `nativeCommand`, `nativeArgs` | Native mode: an empty `nativeCommand` runs the image's ENTRYPOINT; `nativeArgs` replaces its CMD | `[]` |
| `image.registry` | Registry put before `repository` | `""` |
| `image.repository`, `.tag`, `.digest` | The image; a `sha256:` digest replaces one in the tag | `supercorp/supergateway`, `4.5.0-uvx` pinned by digest, `""` |
| `image.pullPolicy`, `imagePullSecrets` | How the image is pulled | `IfNotPresent`, `[]` |
| `global.imageRegistry` | Registry for the server and test images without their own; put before `repository` even if that names one | |
| `global.imagePullSecrets` | Names or `{name: ...}` objects, listed ahead of `imagePullSecrets` | |
| `server.transport` | `streamableHttp` or `sse` (supergateway mode) | `streamableHttp` |
| `server.port` | Port the container listens on | `8000` |
| `server.path` | MCP endpoint path, starting with `/`; `sse` always uses `/sse` | `/mcp` |
| `server.healthEndpoint` | Health path, starting with `/`; see [Probes](#probes) | `""` |
| `server.healthCheck` | `server` tests your server; `gateway` tests supergateway only | `server` |
| `server.stateful` | One server process per client session | `false` |
| `server.sessionTimeout` | Idle session lifetime in milliseconds, at least `1000` | `1800000` |
| `server.extraArgs` | Extra supergateway flags | `[]` |
| `replicaCount` | Number of pods; see [Several replicas](#several-replicas) | `1` |
| `strategy` | Deployment strategy; empty is a 25% rolling update, or `Recreate` where persistence needs it. See [Rollout](#rollout) | `{}` |
| `revisionHistoryLimit`, `minReadySeconds`, `deploymentAnnotations` | On the Deployment | unset, `0`, `{}` |
| `podDisruptionBudget.enabled` | Create a PodDisruptionBudget | `false` |
| `podDisruptionBudget.minAvailable`, `.maxUnavailable`, `.unhealthyPodEvictionPolicy` | Set at most one of the first two, a number or percentage; neither means `maxUnavailable: 1`. The policy is `IfHealthyBudget` or `AlwaysAllow` | `""` |
| `autoscaling.enabled` | Create a HorizontalPodAutoscaler; [stateless only](#autoscaling-and-disruption-budget) | `false` |
| `autoscaling.minReplicas`, `.maxReplicas` | Replica bounds | `1`, `3` |
| `autoscaling.targetCPUUtilizationPercentage`, `.targetMemoryUtilizationPercentage`, `.behavior` | Average use as a share of the request (`0` drops the metric), and the autoscaler's `behavior` | `80`, `0`, `{}` |
| `resources.requests` | CPU and memory requests | `50m`, `512Mi` |
| `resources.limits.memory` | Memory limit | `2Gi` |
| `service.type` | `ClusterIP`, `NodePort` or `LoadBalancer` | `ClusterIP` |
| `service.port` | Service port; forwards to `server.port` | `8000` |
| `service.nodePort` | Fixed node port, for `NodePort` or `LoadBalancer`; `0` leaves it unset | `0` |
| `service.annotations`, `.labels` | On the Service only | `{}` |
| `service.appProtocol` | `appProtocol` of the `http` port; see [agentgateway](#agentgateway) | `""` |
| `service.loadBalancerSourceRanges`, `.loadBalancerClass` | For a `LoadBalancer` only | `[]`, `""` |
| `service.internalTrafficPolicy`, `.externalTrafficPolicy`, `.trafficDistribution` | As in a Service spec; `externalTrafficPolicy` needs `NodePort` or `LoadBalancer` | `""` |
| `service.sessionAffinity` | `None` or `ClientIP`; see [Several replicas](#several-replicas) | `""` |
| `extraPorts` | Extra ports: `name` (unique, not `http`), `containerPort`, `servicePort` (default `containerPort`) | `[]` |
| `networkPolicy.enabled` | Create the [NetworkPolicy](#networkpolicy) | `false` |
| `networkPolicy.allowFrom`, `.egress` | Peers that may connect; egress rules, where empty leaves egress open | `[{podSelector: {}}]`, `[]` |
| `httpRoute.enabled` | Create an [HTTPRoute](#gateway-api) | `false` |
| `httpRoute.parentRefs`, `.hostnames` | Gateways to attach to (required), and host names | `[]` |
| `httpRoute.annotations`, `.labels` | On the HTTPRoute | `{}` |
| `httpRoute.matches`, `.filters`, `.timeouts` | For the one rule; `timeouts` takes `request` and `backendRequest` | `[]`, `[]`, `{}` |
| `env`, `secrets`, `existingSecret` | String environment variables in a ConfigMap or a Secret; `existingSecret` names a Secret to load instead of `secrets` | `{}`, `{}`, `""` |
| `extraEnv`, `extraEnvFrom` | A container's `env` and `envFrom` entries | `[]` |
| `extraVolumes`, `extraVolumeMounts` | More volumes and mounts; the name `tmp` and path `/tmp` are taken | `[]` |
| `config.mountPath`, `.files` | Files from a ConfigMap, as file name to content, and where they appear; see [Config files and storage](#config-files-and-storage) | `/config`, `{}` |
| `persistence.enabled`, `.existingClaim` | Mount a PersistentVolumeClaim: a new one, or yours | `false`, `""` |
| `persistence.size`, `.storageClass` | For the new claim; an empty class takes the cluster's default | `1Gi`, `""` |
| `persistence.accessModes` | `ReadWriteOnce`, `ReadWriteMany`, `ReadWriteOncePod`; set it to match an existing claim | `[ReadWriteOnce]` |
| `persistence.mountPath`, `.annotations` | Mount path, and annotations on the new claim | `/data`, `{}` |
| `initContainers`, `extraContainers` | More containers, each with `name` and `image`; see [Security notes](#security-notes) | `[]` |
| `startupProbe`, `livenessProbe`, `readinessProbe`, `lifecycle` | See [Probes](#probes); container lifecycle hooks | see Probes, `{}` |
| `helmTest.enabled`, `.expect` | Add the [`helm test`](#helm-test) pod; `tools` or `unauthorized` | `true`, `tools` |
| `helmTest.image.registry`, `.repository`, `.tag`, `.digest` | Image for the test pod, which needs `node`; as `image.*` | `""`, `ghcr.io/hmetcalfew/images/helm-test-node`, `24.24.0-r1` pinned by digest, `""` |
| `serviceAccount.create`, `.name`, `.annotations`, `.automount` | The pod's ServiceAccount; `automount` mounts its API token | `true`, `""`, `{}`, `false` |
| `nameOverride`, `fullnameOverride` | Replace the chart name, or the whole resource name | `""` |
| `podAnnotations`, `podLabels` | Extra pod annotations and labels | `{}` |
| `commonLabels` | Labels on every object and pod, never in a selector; a key the chart sets fails, as it does in `service.labels` and `httpRoute.labels`; those two and `podLabels` win over it | `{}` |
| `enableServiceLinks` | Add variables for other Services to the pod | `false` |
| `podSecurityContext`, `securityContext` | See [Security notes](#security-notes) | |
| `terminationGracePeriodSeconds` | Seconds the pod has to stop | `15` |
| `nodeSelector`, `tolerations`, `affinity` | Scheduling | empty |
| `topologySpreadConstraints` | An entry without a `labelSelector` gets the chart's selector labels | `[]` |
| `priorityClassName`, `runtimeClassName` | PriorityClass of the server pod; RuntimeClass of the server and test pods | `""` |
| `hostAliases`, `dnsConfig`, `dnsPolicy` | As in a pod spec | `[]`, `{}`, `""` |

## Upgrading

From 0.5.x or 0.6.0, read [From 0.8.x or earlier](#from-08x-or-earlier). There is nothing else to change, unless a parent chart sets `global.imageRegistry` or `global.imagePullSecrets`: starting with 0.7.0, they apply to the server and test images. If you patched the Deployment's strategy by hand, set it in `strategy` too, or Helm 3 resets it and Helm 4 reports a conflict.

Pass your values file or use `--reset-then-reuse-values` (Helm 3.14 or newer). Do not use `--reuse-values`: it keeps the old release's values and does not pick up new defaults (from 0.3.x, that keeps the 3.4.1 image, which never stops its `streamableHttp` server processes). With `env` or `config.files`, or with `secrets` and no `existingSecret`, the pod restarts when the chart version changes. Changing `nameOverride` changes the Deployment's immutable selector: the upgrade fails, or resources are replaced under new names.

### From 0.8.x or earlier

The `helm test` pod now runs `ghcr.io/hmetcalfew/images/helm-test-node` instead of the supergateway image. With a private registry mirror (`global.imageRegistry` or `helmTest.image.registry`), the chart looks for it at `<registry>/ghcr.io/hmetcalfew/images/helm-test-node`. A mirror of Docker Hub alone does not have it.

If you override `helmTest.image.repository`, `.tag` or `.digest`, set the repository and the tag together and drop any old digest, or remove the override. Anything you leave out now comes from the new default image.

### From 0.7.x

Read [From 0.8.x or earlier](#from-08x-or-earlier). There is nothing else to change: pass your existing values. From the same values, the manifests differ from 0.7.1 only in the `helm.sh/chart` label, in the checksum annotations that follow from it, which restart the pod as above, and in the `helm test` pod's image and script.

### From 0.3.x

Read [the 0.3.x notes](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.5.2/charts/mcp-server/README.md#upgrading-from-03x) first. Unknown values now fail, the memory request and limit rose to 512Mi and 2Gi, and `sse`, readiness and probes behave differently.
