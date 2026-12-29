`mcp-server` 0.9.0 runs its `helm test` pod on a new image and is built on `mcp-common` 0.2.0.
The supergateway server image and the presets do not change.

`helm test` now retries any request whose connection times out, not only the first. Right after an
upgrade, a request could go to the old pod and fail the test. The test can still fail while the old pod is
stopping: run it again then.

## The new test image

The `helm test` pod now runs `ghcr.io/hmetcalfew/images/helm-test-node` 24.24.0-r1, a Node.js image of
this repository without a shell or npm, in place of the supergateway image
([about the image](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.9.0/images/README.md)).
With a private registry mirror (`global.imageRegistry` or `helmTest.image.registry`), the chart looks for
it at `<registry>/ghcr.io/hmetcalfew/images/helm-test-node`. A mirror of Docker Hub alone does
not have it.

## Upgrading from an earlier version

**Breaking change:** If you override `helmTest.image.repository`, `.tag` or `.digest`, set the repository
and the tag together and drop any old digest, or remove the override. Anything you leave out now comes
from the new default image.

Replace `fetch` with the name of your installed release.

```bash
helm repo update
helm upgrade fetch mcp-helm-charts/mcp-server --version 0.9.0 --reset-then-reuse-values
```

The command needs Helm 3.14 or newer.
The pod restarts if you use `env` or `config.files`, or `secrets` without `existingSecret`, because the
checksum annotations on the pod change with the chart version.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.9.0/README.md#helm-provenance)
and add `--verify --keyring ./helm-public.gpg` to the command.

From a version before 0.8.0, read [Upgrading](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.9.0/charts/mcp-server/README.md#upgrading) first.

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.9.0/charts/mcp-server/README.md)
