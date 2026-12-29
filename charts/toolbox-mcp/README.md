# toolbox-mcp

[![Vulnerabilities in the toolbox-mcp image](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts/reports/badges/toolbox-mcp.json)](https://github.com/HMetcalfeW/mcp-helm-charts/blob/reports/toolbox-mcp.md)

Runs [MCP Toolbox](https://github.com/googleapis/mcp-toolbox) 1.21.0 on Kubernetes, as a Deployment behind a `ClusterIP` Service. It runs the project's own image, `us-central1-docker.pkg.dev/database-toolbox/toolbox/toolbox`, pinned by digest. By default it serves the prebuilt SQLite tools on a scratch database, to try it out.

> [!WARNING]
> **Anyone who can reach the Service can run any SQL on the database.** The default needs no credential and the server asks clients for none. Do not put data you care about behind these defaults.

## Install, test, connect

```bash
helm repo add mcp-helm-charts https://hmetcalfew.github.io/mcp-helm-charts
helm repo update
helm install toolbox-mcp mcp-helm-charts/toolbox-mcp --wait
helm test toolbox-mcp --logs
kubectl port-forward svc/toolbox-mcp 8000:8000
```

Point your MCP client at `http://localhost:8000/mcp`, or at `http://toolbox-mcp.<namespace>.svc.cluster.local:8000/mcp` inside the cluster. These names are for a release called `toolbox-mcp`; the install notes print them for any other.

## What to set

Nothing is required. The default database is `/tmp/demo.db`: each pod has its own, and it is lost when the pod goes.

To change it:

- **Keep the data.** Mount a volume and point `env.SQLITE_DATABASE` at a file on it:

  ```yaml
  persistence:
    enabled: true # a 1Gi claim on /data
  env:
    SQLITE_DATABASE: /data/toolbox.db
  ```

- **Serve something else.** `nativeArgs` holds the server's flags; see [the flags of 1.21.0](https://github.com/googleapis/mcp-toolbox/blob/v1.21.0/cmd/internal/flags.go). Your list replaces the chart's whole list, so keep `--address 0.0.0.0` and `--port 8000`.

## Credentials

The default needs none. If your own configuration reads credentials from environment variables, put them in a file you do not commit, create a Secret from it and name it in `existingSecret`:

```bash
kubectl create secret generic toolbox-mcp-credentials --from-env-file=credentials.env
```

Name the Secret in your values file, beside whatever else you have set there, and upgrade:

```yaml
# toolbox-values.yaml: keep your other values, such as env and persistence, in this file too
existingSecret: toolbox-mcp-credentials
```

```bash
helm upgrade --install toolbox-mcp mcp-helm-charts/toolbox-mcp -f toolbox-values.yaml --wait
```

Pass the file with `-f` on every `helm upgrade`: an upgrade that sets any value without it drops what the file holds. Alternatively, `secrets` in a values file you do not commit makes the chart create the Secret; Helm also stores it in the release record. Never put a credential in `nativeArgs` or `env`. After you change your own Secret, run `kubectl rollout restart deployment/toolbox-mcp`.

## Who can call the tools

Anyone who can reach the Service, without signing in. Every client acts with whatever access the server has to its database.

Traffic is plain HTTP. Do not expose the server outside the cluster without authentication and TLS in front of it. To limit which pods reach it, see [NetworkPolicy](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#networkpolicy).

## Network access

The default database is a file in the pod, so the server reaches no database over the network. The chart passes `--disable-version-check`. Egress is open by default; see `networkPolicy.egress` to close or narrow it.

## What `helm test` proves

It initializes an MCP session and passes when `tools/list` returns at least one tool. No tool is called, so it does not run SQL or show that a database works. The test pod stays after the run: `kubectl delete pod toolbox-mcp-test`.

## Verify the signature

Each release is signed. Follow [Verify a chart release](https://github.com/HMetcalfeW/mcp-helm-charts/blob/toolbox-mcp-0.2.0/README.md#verify-a-chart-release) before you install.

## Parameters

`helm show values mcp-helm-charts/toolbox-mcp` prints what this chart sets. Every other value, set at the top level, is in the [full parameter list](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).
