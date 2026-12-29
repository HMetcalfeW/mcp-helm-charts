`mcp-common` 0.2.0 changes the default image of the `helm test` pod. The templates do not change.

## The new test image

The `helm test` pod now runs `ghcr.io/hmetcalfew/images/helm-test-node` 24.24.0-r1, a Node.js image of
this repository without a shell or npm, in place of the supergateway image
([about the image](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-common-0.2.0/images/README.md)).
With a private registry mirror (`global.imageRegistry` or `helmTest.image.registry`), the chart looks for
it at `<registry>/ghcr.io/hmetcalfew/images/helm-test-node`. A mirror of Docker Hub alone does
not have it.

## Upgrading from an earlier version

`mcp-common` is a library: you cannot install it, so there is no release to upgrade. A chart built on it
takes this version in a release of its own.

**Breaking change:** A chart that overrides `helmTest.image.repository`, `.tag` or `.digest` must set the
repository and the tag together and drop any old digest, or remove the override. Anything it leaves out
now comes from the new default image.

To verify the chart signature, follow the
[verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-common-0.2.0/README.md#verify-a-chart-release).

[Chart README](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-common-0.2.0/charts/mcp-common/README.md)
