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

## Helm provenance setup

Activate provenance after the `mcp-server` 0.7.0 publication completes. Before merging the workflow,
create a dedicated, passphrase-protected RSA OpenPGP signing key in an isolated GnuPG home. Use
`MCP Helm Charts Release Signing` in its UID and give Helm a binary secret-key export compatible
with Helm 3 and 4. Keep a private offline backup and a revocation certificate, with a plan for
publishing the revocation if the key is compromised.

- Review and commit only the armored public key as `keys/helm.asc` and its full uppercase primary
  fingerprint as `keys/helm.fingerprint`. Distribute that fingerprint through an independent trusted
  channel and publish the public key at a stable, versioned URL.
- In the protected `release` environment, require maintainer approval and restrict deployments to
  `main`. Set `HELM_SIGNING_KEYRING_B64` to the base64-encoded binary secret-key export and
  `HELM_SIGNING_PASSPHRASE` to its passphrase. Keep both values out of the repository and logs.
- On the next chart version bump, add the real public-key URL and fingerprint as
  [the Artifact Hub signing-key annotation](https://artifacthub.io/docs/topics/annotations/helm/).
- Rotate the public pin and environment secrets together before signing a new version. Preserve each
  prior public key at its versioned URL and record the releases it signed. Keep the current chart's
  key active until its GitHub and OCI publication completes, and publish revocations when required.

The publisher reuses verified release pairs on retry. If a GitHub release is missing an asset or
has an invalid pair, recover the original pair or have the maintainer remove the incomplete release
and its tag before starting a new approved run. If a publisher retry has lost access to its approved
artifact, start a new approved run.

## Withdrawn charts

The `atlassian` chart was removed. Do not use versions 0.1.0 to 0.1.2: their `mcp/atlassian:latest` image lacks the v0.22.0 fixes, so anyone reaching the server can use your account with no login ([GHSA-vc8m-84rp-53hx](https://github.com/sooperset/mcp-atlassian/security/advisories/GHSA-vc8m-84rp-53hx)) or a made-up token ([GHSA-wrhw-j3f9-8vc6](https://github.com/sooperset/mcp-atlassian/security/advisories/GHSA-wrhw-j3f9-8vc6)).

If you installed it:

1. Run `helm uninstall <release> -n <namespace>`.
2. Delete any Secret you created for it (`existingSecret`); the uninstall leaves it.
3. Rotate the API token if untrusted workloads could reach the Service.
