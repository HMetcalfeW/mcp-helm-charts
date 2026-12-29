`mcp-server` 0.8.1 is built on `mcp-common` 0.1.1 and adds a vulnerability badge to the chart README.
The supergateway image, the templates, the default values and the presets are the same as in 0.8.0.
`helm test` now tries again when its first connection times out right after an install.
The pass line names the attempt when it took more than one.

## Upgrading from 0.8.0

There are no values to change. Replace `fetch` with the name of your installed release.

```bash
helm repo update
helm upgrade fetch mcp-helm-charts/mcp-server --version 0.8.1 --reset-then-reuse-values
```

The command needs Helm 3.14 or newer.
The pod restarts if you use `env` or `config.files`, or `secrets` without `existingSecret`, because the
checksum annotations on the pod change with the chart version.

From an older version, read [Upgrading](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.8.1/charts/mcp-server/README.md#upgrading) first.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.8.1/README.md#helm-provenance)
and add `--verify --keyring ./helm-public.gpg` to the command.

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.8.1/charts/mcp-server/README.md)
