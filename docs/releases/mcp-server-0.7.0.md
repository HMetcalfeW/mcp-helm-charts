Scale it, route to it, give it storage, lock it down. Every new feature is off by default, and the server image is unchanged (supergateway 4.5.0).

0.6.0 was never published. Everything planned for it is here, so these are the changes since 0.5.2.

## Highlights

- **Autoscaling and availability.** A HorizontalPodAutoscaler for stateless servers, a PodDisruptionBudget and topology spread constraints.
- **Several replicas with sessions.** `service.sessionAffinity: ClientIP` lets a stateful or `sse` server run more than one replica. Before, the chart refused.
- **Gateway API.** An `HTTPRoute` to your Gateway, and `service.appProtocol` for gateways that speak MCP, such as agentgateway.
- **NetworkPolicy.** Choose who may reach the server and what it may reach. `helm test` keeps working with it on.
- **Storage and config files.** A PersistentVolumeClaim that survives `helm uninstall`, and files mounted read-only from your values.
- **Presets.** Values files that run the GitHub, Perses and MCP Toolbox servers, from images pinned by digest.
- **MCP 2026-07-28.** `helm test` passes servers that speak only the new protocol version. Older servers get the same requests as before.

## Try it

A preset:

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install toolbox mcp-helm-charts/mcp-server --version 0.7.0 --wait \
  -f https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/mcp-server-0.7.0/charts/mcp-server/presets/toolbox.yaml
helm test toolbox --logs
```

Your own server, scaled and behind a gateway:

```yaml
command: "uvx mcp-server-fetch"
resources: {requests: {cpu: 500m}}
autoscaling: {enabled: true, maxReplicas: 5}
podDisruptionBudget: {enabled: true}
httpRoute:
  enabled: true
  parentRefs: [{name: my-gateway, namespace: gateway-system}]
  hostnames: [mcp.example.com]
networkPolicy:
  enabled: true
  allowFrom:
    - podSelector: {}
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: gateway-system}}
```

It needs the Gateway API CRDs, metrics-server, and a Gateway listener whose `allowedRoutes` admits your namespace; by default a listener admits only its own. If the gateway's pods run in another namespace than the Gateway, admit that one in `allowFrom`.

The chart adds no authentication. Put it in front of the server before you expose one outside the cluster.

## Upgrading from 0.5.x

```bash
helm repo update
helm upgrade <release> mcp-helm-charts/mcp-server --version 0.7.0 --reset-then-reuse-values
```

The command needs Helm 3.14 or newer. From 0.3.x, read [its upgrade notes](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.5.2/charts/mcp-server/README.md#upgrading-from-03x) first.

Most releases need no changes. The pod restarts if you use `env`, or `secrets` without `existingSecret`, or if the first point below applies. Check these three:

- **A parent chart sets `global.imageRegistry` or `global.imagePullSecrets`.** The chart ignored them before. They now apply to the server and test images.
- **You patched the Deployment's strategy by hand.** Set it in `strategy` too, or Helm 3 resets it and Helm 4 reports a conflict.
- **You use Helm 4 and want `persistence` or `strategy.type: Recreate`.** Upgrade to 0.7.0 first, then turn it on in a second upgrade.

## Everything new

| Area | Settings |
|---|---|
| Scaling | `autoscaling`, `podDisruptionBudget`, `topologySpreadConstraints`, `priorityClassName` |
| Networking | `httpRoute`, `networkPolicy`; under `service`: `sessionAffinity`, `appProtocol`, `nodePort`, `labels`, `internalTrafficPolicy`, `externalTrafficPolicy`, `trafficDistribution`, `loadBalancerClass` |
| Storage and files | `persistence`, `config.files` |
| Pod | `initContainers`, `extraContainers`, `hostAliases`, `dnsPolicy`, `dnsConfig`, `runtimeClassName` |
| Rollout | `minReadySeconds`, `revisionHistoryLimit`, `deploymentAnnotations` |
| Images | `image.registry`, `image.digest`, the same two under `helmTest.image`, `global.imageRegistry`, `global.imagePullSecrets` |
| Every object | `commonLabels` |

Changed:

- `helm test` names the MCP version it used. A failure names the request and the server's error, and a refused first connection is retried for 10 seconds.
- `imagePullSecrets` takes plain names as well as objects, and drops duplicates.
- The Deployment writes out the default rollout strategy, so that Helm 4 can change it later.

## Tested

Installed with Helm 3 and 4 in a namespace that enforces the `restricted` Pod Security Standard, and upgraded from 0.5.2. Autoscaling, storage, session affinity, routing through agentgateway and all three presets ran on Kubernetes 1.37 (kind). Not tested: cloud disks, other gateways, and the GitHub and Perses presets with a real token or Perses server.

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.7.0/charts/mcp-server/README.md) · [All changes since 0.5.2](https://github.com/HMetcalfeW/mcp-helm-charts/compare/mcp-server-0.5.2...mcp-server-0.7.0)
