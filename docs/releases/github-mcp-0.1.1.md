`github-mcp` 0.1.1 is built on `mcp-common` 0.1.1 and adds a vulnerability badge to the chart README.
The GitHub MCP server image, the templates and the default values are the same as in 0.1.0.
`helm test` now tries again when its first connection times out right after an install.
The pass line names the attempt when it took more than one.

## Upgrading from 0.1.0

There are no values to change. Replace `github-mcp` with the name of your installed release.

```bash
helm repo update
helm upgrade github-mcp mcp-helm-charts/github-mcp --version 0.1.1 --reset-then-reuse-values
```

The command needs Helm 3.14 or newer.
With the default values the pod does not restart. It restarts if you set `env`, or `secrets` without
`existingSecret`, because the checksum annotations on the pod change with the chart version.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/github-mcp-0.1.1/README.md#verify-a-chart-release)
and add `--verify --keyring ./helm-public.gpg` to the command.

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/github-mcp-0.1.1/charts/github-mcp/README.md)
