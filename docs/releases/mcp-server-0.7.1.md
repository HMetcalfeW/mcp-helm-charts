This is the first `mcp-server` release with a native Helm provenance signature. Helm can verify
the chart from the Helm repository. After the Helm release, the workflow publishes the same chart
and provenance to GHCR and signs the OCI manifest with keyless Cosign.

Confirm the signing key's fingerprint and prepare a public keyring before using `--verify`.
Follow the [verification guide](https://github.com/HMetcalfeW/mcp-helm-charts/blob/mcp-server-0.7.1/README.md#helm-provenance).

## Upgrading from 0.7.0

This release is a metadata update with no breaking changes. Use the same values as before.
After preparing `helm-public.gpg`, replace `fetch` with the name of your installed release.

```bash
helm repo update
helm upgrade fetch mcp-helm-charts/mcp-server --version 0.7.1 --reset-then-reuse-values \
  --verify --keyring ./helm-public.gpg
```

From an older version, read the [0.7.0 upgrade notes](https://github.com/HMetcalfeW/mcp-helm-charts/releases/tag/mcp-server-0.7.0).
