`mcp-server` is now built on `mcp-common`, a library chart that holds its templates and default
values. Your values and the presets stay the same. You still install one chart: the `mcp-server`
archive includes the library.

This release is made together with the first releases of `atlassian-mcp`, `github-mcp`,
`perses-mcp` and `toolbox-mcp`, which have a chart to themselves.

## What changed

- The chart's templates moved into the `mcp-common` library.
- The named templates are renamed from `mcp-server.*` to `mcp-common.*`, for example
  `mcp-server.fullname` is now `mcp-common.fullname`. This matters only if templates of your own,
  such as in a parent chart, include them.
- `mcp-common` is now a known key in your values, because Helm puts the library's values there.
  Leave it alone.
- To install from a clone of the repository, run `helm dependency build charts/mcp-server` first.

From the same values, the manifests differ from 0.7.1 only in the `helm.sh/chart` label, which names
the chart version, and in the checksum annotations that follow from it.

## Upgrading from 0.7.x

There are no values to change. Replace `fetch` with the name of your installed release.

```bash
helm repo update
helm upgrade fetch mcp-helm-charts/mcp-server --version 0.8.0 --reset-then-reuse-values
```

The command needs Helm 3.14 or newer. The pod restarts if you use `env` or `config.files`, or
`secrets` without `existingSecret`, as with any change of chart version.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.8.0/README.md#helm-provenance)
and add `--verify --keyring ./helm-public.gpg` to the command.

From an older version, read the [0.7.0 upgrade notes](https://github.com/HMetcalfeW/mcp-helm-charts/releases/tag/mcp-server-0.7.0).

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.8.0/charts/mcp-server/README.md)
