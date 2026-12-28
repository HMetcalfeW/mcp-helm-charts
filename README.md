# Vulnerability reports

Known vulnerabilities in the container images that the Helm charts on `main` pin, as Trivy reported them on 2026-12-28.

The counts are for each chart's main image; a chart's page lists each finding, and those of its `helm test` image. The images are built upstream, so most findings can only be fixed there. A finding is a match on the version of a package. It does not say whether the server can be attacked through it.

| Chart | Version | Critical | High | Medium | Low | Unknown |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| [atlassian-mcp](atlassian-mcp.md) | 0.1.0 | 1 | 10 | 9 | 4 | 0 |
| [github-mcp](github-mcp.md) | 0.1.0 | 0 | 8 | 34 | 19 | 4 |
| [mcp-server](mcp-server.md) | 0.8.0 | 1 | 53 | 46 | 19 | 0 |
| [perses-mcp](perses-mcp.md) | 0.1.0 | 0 | 6 | 4 | 0 | 5 |
| [toolbox-mcp](toolbox-mcp.md) | 0.1.0 | 0 | 7 | 31 | 12 | 0 |
