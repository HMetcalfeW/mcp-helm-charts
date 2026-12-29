`atlassian-mcp` 0.2.0 runs a hardened mcp-atlassian image from this repository, and a new image for its
`helm test` pod. It is built on `mcp-common` 0.2.0.

`helm test` now retries any request whose connection times out, not only the first. Right after an
upgrade, a request could go to the old pod and fail the test. The test can still fail while the old pod is
stopping: run it again then.

## The hardened server image

The server now runs `ghcr.io/hmetcalfew/images/mcp-atlassian:0.25.2-r1`, pinned by digest
([about the image](https://github.com/HMetcalfeW/mcp-helm-charts/blob/atlassian-mcp-0.2.0/images/README.md)).

- It is an unofficial repackaging of the same mcp-atlassian 0.25.2 build that upstream's image holds.
  The mcp-atlassian project does not publish or support it.
- It has no shell, no package manager and no other system tools.
- On 2026-12-28, Trivy found 3 known vulnerabilities in it, all in `orjson` and without a fix, against
  24 in upstream's image.

## The new test image

The `helm test` pod now runs `ghcr.io/hmetcalfew/images/helm-test-node` 24.24.0-r1, a Node.js image of
this repository without a shell or npm, in place of the supergateway image
([about the image](https://github.com/HMetcalfeW/mcp-helm-charts/blob/atlassian-mcp-0.2.0/images/README.md)).
With a private registry mirror (`global.imageRegistry` or `helmTest.image.registry`), the chart looks for
it at `<registry>/ghcr.io/hmetcalfew/images/helm-test-node`. A mirror of Docker Hub alone does
not have it.

With `global.imageRegistry` or `image.registry`, it looks for the server image at
`<registry>/ghcr.io/hmetcalfew/images/mcp-atlassian`.

## Upgrading from an earlier version

**Breaking changes:**

- An `exec` probe, `lifecycle` hook or `nativeCommand` that runs a shell or a system tool in the server
  container no longer works. The image holds only Python and the server: `sh`, `sleep`, `cat` and `wget`
  do not start. With such a startup or readiness probe, the pod never becomes Ready. Such a liveness
  probe no longer checks the server. Remove a `preStop` hook that runs `sleep`. A `postStart` hook that
  cannot start its command makes Kubernetes kill the container, so the pod keeps restarting. An init or
  extra container that runs this image cannot use these tools either.
- If you override `image.repository`, `.tag` or `.digest`, set the repository and the tag together and
  drop any old digest, or remove the override. Anything you leave out now comes from the new default image.
- If you override `helmTest.image.repository`, `.tag` or `.digest`, set the repository and the tag
  together and drop any old digest, or remove the override. Anything you leave out now comes from the new
  default image.

Replace `atlassian-mcp` with the name of your installed release.

```bash
helm repo update
helm upgrade atlassian-mcp mcp-helm-charts/atlassian-mcp --version 0.2.0 --reset-then-reuse-values
```

The command needs Helm 3.14 or newer.
The server pod restarts with the new image.

## Go back to upstream's image

Add these values to your own, and pass them on each upgrade:

```yaml
image:
  repository: ghcr.io/sooperset/mcp-atlassian
  tag: "0.25.2@sha256:323d53db44e865a498430425e7541d9e4dab629a90443c17816645f9cacc949b"
```

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/atlassian-mcp-0.2.0/README.md#verify-a-chart-release)
and add `--verify --keyring ./helm-public.gpg` to the command.

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/atlassian-mcp-0.2.0/charts/atlassian-mcp/README.md)
