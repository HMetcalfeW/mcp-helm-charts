`toolbox-mcp` 0.1.1 is built on `mcp-common` 0.1.1 and adds a vulnerability badge to the chart README.
The MCP Toolbox image, the templates and the default values are the same as in 0.1.0.
`helm test` now tries again when its first connection times out right after an install.
The pass line names the attempt when it took more than one.

## Upgrading from 0.1.0

There are no values to change. Replace `toolbox-mcp` with the name of your installed release.

```bash
helm repo update
helm upgrade toolbox-mcp mcp-helm-charts/toolbox-mcp --version 0.1.1 --reset-then-reuse-values
```

The command needs Helm 3.14 or newer.
The pod restarts: the chart sets `env` by default, and the checksum annotation on the pod
changes with the chart version. The default scratch database in `/tmp` is lost with the old pod.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/toolbox-mcp-0.1.1/README.md#verify-a-chart-release)
and add `--verify --keyring ./helm-public.gpg` to the command.

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/toolbox-mcp-0.1.1/charts/toolbox-mcp/README.md)
