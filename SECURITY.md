# Security Policy

## Supported versions

Only the latest released version of each chart receives security fixes. A fix ships as a new chart version; older versions are not patched. The `atlassian` chart gets no fixes; see [Withdrawn charts](#withdrawn-charts).

## Reporting a vulnerability

Do not open a public issue. Use [Report a vulnerability](https://github.com/HMetcalfeW/mcp-helm-charts/security/advisories/new) on the Security tab; the report is visible only to you and the maintainer.

Include what you can:

- The chart and its version
- The values that trigger the problem, with every secret removed
- The relevant excerpt of the `helm template` output
- What you expected and what you observed

## Scope

In scope:

- Chart defaults and rendered manifests: security contexts, Secret handling, exposed ports and service accounts
- Chart documentation that leads to insecure use
- This repository's CI and release workflows
- A chart default that pins a known-vulnerable image (the fix is a pin bump)

Out of scope: vulnerabilities in an MCP server or its image. Report those to the upstream project, and supergateway problems to [supercorp-ai/supergateway](https://github.com/supercorp-ai/supergateway). A problem that reproduces with the image alone is upstream; one in what `helm template` renders belongs here.

## What happens next

The report is handled and the fix coordinated privately in the advisory. A chart fix is released as a new chart version, normally a patch, with a `kind: security` entry in `artifacthub.io/changes` and `artifacthub.io/containsSecurityUpdates: "true"`. A fix to CI or release workflows is a commit to `main`.

This project is maintained by one person on a best-effort basis.

## Withdrawn charts

The `atlassian` chart was removed. Do not use versions 0.1.0 to 0.1.2: their `mcp/atlassian:latest` image lacks the v0.22.0 fixes, so anyone reaching the server can use your account with no login ([GHSA-vc8m-84rp-53hx](https://github.com/sooperset/mcp-atlassian/security/advisories/GHSA-vc8m-84rp-53hx)) or a made-up token ([GHSA-wrhw-j3f9-8vc6](https://github.com/sooperset/mcp-atlassian/security/advisories/GHSA-wrhw-j3f9-8vc6)).

If you installed it:

1. Run `helm uninstall <release> -n <namespace>`.
2. Delete any Secret you created for it (`existingSecret`); the uninstall leaves it.
3. Rotate the API token if untrusted workloads could reach the Service.
