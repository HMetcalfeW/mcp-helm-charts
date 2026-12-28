# mcp-common

A [Helm library chart](https://helm.sh/docs/topics/library_charts/) with the templates and default values of the Model Context Protocol (MCP) server charts in this repository.

**You cannot install it.** Install a chart built on it instead; each one's archive already contains this library:

- [`mcp-server`](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/mcp-server), for any server;
- [`atlassian-mcp`](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/atlassian-mcp), [`github-mcp`](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/github-mcp), [`perses-mcp`](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/perses-mcp) or [`toolbox-mcp`](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/toolbox-mcp), for that server.

It promises no stability before 1.0.0: any release may rename a named template or change what it renders.

## What it holds

- One named template, `mcp-common.<object>`, for each Kubernetes object a chart renders, and one for the install notes.
- The helper templates those use.
- The default values, under `exports.defaults`.

The parameters are documented in [`mcp-server`'s README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).

## Using these charts in a parent chart

A parent chart can depend on a product chart once, aliased or not, on Helm 3 and 4, and on `mcp-server` twice. On Helm 3 it cannot use the same product chart twice (two aliases, or one plain entry and one alias): rendering fails with `nil pointer evaluating interface {}.create`, so use Helm 4 or a separate release for each instance.

## How a chart in this repository uses it

A chart depends on the library by path, at an exact version, and commits its `Chart.lock`:

```yaml
dependencies:
  - name: mcp-common
    version: 0.1.0
    repository: file://../mcp-common
```

A product chart, one named after a server, also adds `import-values`, which brings the library's defaults to the top level of its values, so they are set flat, as in `--set replicaCount=2`:

```yaml
dependencies:
  - name: mcp-common
    version: 0.1.0
    repository: file://../mcp-common
    import-values:
      - defaults
```

`mcp-server` does not: it keeps the full defaults in its own `values.yaml`.

Each file in the chart's `templates/` is one line, such as `{{ include "mcp-common.deployment" . }}`. The templates read some files from the chart that includes them, so that chart needs its own `files/mcp-check.js`.
