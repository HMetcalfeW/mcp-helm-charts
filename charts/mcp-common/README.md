# mcp-common

A [Helm library chart](https://helm.sh/docs/topics/library_charts/) with the templates and default values of the Model Context Protocol (MCP) server charts in this repository.

**You cannot install it.** Install [`mcp-server`](https://github.com/HMetcalfeW/mcp-helm-charts/tree/main/charts/mcp-server) instead; its archive already contains this library.

It promises no stability before 1.0.0: any release may rename a named template or change what it renders.

## What it holds

- One named template, `mcp-common.<object>`, for each Kubernetes object a chart renders, and one for the install notes.
- The helper templates those use.
- The default values, under `exports.defaults`.

The parameters are documented in [`mcp-server`'s README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/main/charts/mcp-server/README.md#parameters).

## How a chart in this repository uses it

A chart depends on the library by path, at an exact version, and commits its `Chart.lock`:

```yaml
dependencies:
  - name: mcp-common
    version: 0.1.0
    repository: file://../mcp-common
```

Each file in the chart's `templates/` is one line, such as `{{ include "mcp-common.deployment" . }}`. The templates read some files from the chart that includes them, so that chart needs its own `files/mcp-check.js`.
