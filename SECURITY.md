# Security Policy

## Supported versions

Only the latest released version of each chart receives security fixes. A fix ships as a new chart version; older versions are not patched.

## Reporting a vulnerability

Please do not open a public issue for a security problem.

Report it privately through the Security tab: open [Report a vulnerability](https://github.com/HMetcalfeW/mcp-helm-charts/security/advisories/new). Only the maintainer can read the report.

Include as much of this as you can:

- The chart and its version
- The values that trigger the problem, with every secret removed
- The relevant excerpt of the rendered manifest (`helm template`)
- What you expected and what you observed

## Scope

In scope:

- Chart defaults
- Rendered manifests: security contexts, Secret handling, exposed ports and service accounts
- Chart documentation that leads to insecure use
- This repository's CI and release workflows
- A chart default that pins a known-vulnerable image (the fix is a pin bump)

Out of scope: vulnerabilities in an MCP server or its container image. Report those to the upstream project; the `sources` field in each chart's `Chart.yaml` links to it. To tell which side a problem is on:

- If it reproduces with the image alone, without any chart, it is an upstream problem.
- If it is in what `helm template` renders, it is a problem in this repository.

## What happens next

The report is handled privately in the advisory, and the fix is coordinated there. A fix is released as a patch version of the affected chart. That version's `artifacthub.io/changes` includes an entry of `kind: security`, and the chart sets `artifacthub.io/containsSecurityUpdates: "true"`.

This project is maintained by one person on a best-effort basis.
