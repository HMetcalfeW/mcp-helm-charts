# Images

This repository's own repackaging of upstream software, with fewer packages in each image. These images are unofficial: the upstream projects do not publish or support them. `atlassian-mcp` runs the mcp-atlassian image, and the `helm test` pod of each installable chart runs the Node.js image.

| Image | Holds | Built from |
|-------|-------|------------|
| `ghcr.io/hmetcalfew/images/mcp-atlassian` | [mcp-atlassian](https://github.com/sooperset/mcp-atlassian), a community project | upstream's image and a Python Alpine image |
| `ghcr.io/hmetcalfew/images/helm-test-node` | Node.js only, for the charts' `helm test` | the official Node.js Alpine image |

## What goes in an image

- The upstream build, copied by digest. No fork, no source patch and no changed dependency.
- A final stage from `scratch`, running as UID and GID 10001.
- No shell, `apk`, `pip` or `npm`.
- The `apk` database, so that scanners see each package.
- The license files of the packaged software and of its runtime.
- `linux/amd64` and `linux/arm64`.

Each folder holds a `Dockerfile` and a `tag`. Every `FROM` is pinned by tag and `sha256` digest, or names an earlier stage or `scratch`. The `tag` file holds `X.Y.Z-r<N>`: `X.Y.Z` is the version of the packaged software, as in the first `FROM` line. The `org.opencontainers.image.version` label in the `Dockerfile` repeats the tag, and is set once.

A `--from` or `--mount` source is also an earlier stage or a pinned image. A `Dockerfile` has no parser directive (such as `# syntax=`), heredoc or `ADD`. No stage is named `scratch`, and no label key holds a `$`. `make check-hardened-images` checks all of this.

## Licenses

An image holds software under more than one license, so it has no `org.opencontainers.image.licenses` label. `/usr/share/licenses/alpine-packages.txt` in each image lists every Alpine package with its version, license, project URL and aports commit. `/usr/share/licenses/spdx/` holds the texts of the GPL and LGPL licenses that those packages name.

mcp-atlassian leaves out `readline` and `gdbm`, which are under GPL-3.0, and the Python modules that need them.

## Scan results

These are from local `linux/arm64` builds on 2026-12-28:

- Trivy found 3 vulnerabilities in the repackaged mcp-atlassian 0.25.2, and 24 in upstream's image. The 3 are in `orjson` and have no fix.
- The repackaged image's full tools list was identical to upstream's.
- Trivy found none in the Node.js image.

Trivy does not see the Python or Node.js runtime itself, in these images or in upstream's. So a clean scan is not enough: Dependabot keeps the base pins fresh.

## Maintenance

A published tag is never moved or reused. A tag that `main` has used stays with that folder's contents: CI fails a pull request whose folder differs from any of them, even one that was since reverted. So a change needs a new tag, one that `main` has not used. Only an exact revert goes back to an old tag.

| Change | New tag |
|--------|---------|
| A rebuild for a fix in a base image or package | Raise `N` |
| A new upstream version | That version, starting again at `r1` |

To rebuild when no file needs to change, raise `N` alone.

The daily update check proposes a new tag for the charts 7 days after it first records the tag, and each newer rebuild starts that wait again. For an urgent fix, do not wait: run `bash scripts/update-chart-image.sh <repository> <tag> <digest>` on a branch.

Dependabot opens a pull request each week for a newer `FROM` line. It does not change the `tag` file or the version label in the `Dockerfile`, so raise both on its branch. CI fails until you do.

The Python base of mcp-atlassian must keep upstream's minor version, now 3.13: the virtual environment copied from upstream works only with that one. Dependabot is set to skip a new Python minor and a new Node.js major, which stays on an LTS line.

Dependabot does not update four helper images. Move their tag and digest by hand:

- `binfmt` and BuildKit, pinned in the publish workflow and in `lint-test.yaml`. `make check-hardened-images` fails when the two files differ.
- The SBOM scanner, pinned in `scripts/publish-hardened-image.sh`.
- The throwaway registry, pinned in `lint-test.yaml`.

## Build and test

```bash
make check-hardened-images                       # the rules above; no Docker
make test-publish-hardened-image                 # the publish script, against stubs
make test-hardened-image IMAGE=mcp-atlassian     # build for this machine and test; needs Docker and Node.js
make test-hardened-image-rejections              # the image test rejects broken images; needs Docker
```

A pull request that touches the images, their scripts and tests, the three scripts that the image test borrows (`mcp-check.js`, `mock-mcp-server.js` and `print-mcp-tools.js`) or `lint-test.yaml` builds, tests and Trivy-scans each image on amd64 and arm64. A change to the `Makefile` alone builds nothing.

The amd64 jobs also rehearse the publish of both platforms, unsigned, against a registry on the runner. The tests that the image test rejects broken images run once, in the `mcp-atlassian` job on arm64.

In the scan of these images, a CRITICAL vulnerability with a fix gives a warning and blocks nothing: the image keeps upstream's dependencies unchanged, so it can usually only wait for upstream. The weekly scan decides for every image a chart pins.

## Publishing

[`publish-hardened-images.yaml`](../.github/workflows/publish-hardened-images.yaml) runs on a merge to `main` that changes `images/`, and by hand on `main`. Only the maintainer starts or re-runs it. For each image it runs `scripts/publish-hardened-image.sh`:

1. If the tag exists, it verifies that this workflow signed it, and changes nothing. If it cannot verify that, it fails.
2. It builds both platforms, with an SBOM and provenance, and pushes by digest without a tag.
3. It tests both platforms of that digest, `linux/arm64` under QEMU.
4. It signs the digest with Cosign and verifies the signature.
5. It adds the tag.

A failure before step 5 leaves no tag, so a re-run starts again. If the signature of an existing tag does not verify, re-run the failed jobs first: the check itself can fail for a passing reason. Raise `N` only if it fails again.

### First publication of a new image

After the first publication of a new image, the maintainer checks that a lookup without any sign-in works:

```bash
anon="$(mktemp -d)"
# The placeholder entry keeps Docker from using a login saved in your system's credential store.
printf '{"auths":{"example.invalid":{}}}\n' > "$anon/config.json"
DOCKER_CONFIG="$anon" docker manifest inspect ghcr.io/hmetcalfew/images/<name>:<tag>
```

Only if the lookup fails, the maintainer opens the package's settings and changes its visibility to public, which cannot be undone. Then run the lookup again.

## Verify a signature

Each image is signed by digest, keyless. Verify it with Cosign v3:

```bash
image=ghcr.io/hmetcalfew/images/mcp-atlassian
tag=0.25.2-r1
digest="$(docker buildx imagetools inspect "$image:$tag" --format '{{json .Manifest}}' | jq -r .digest)"
cosign verify \
  --certificate-identity https://github.com/HMetcalfeW/mcp-helm-charts/.github/workflows/publish-hardened-images.yaml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  "$image@$digest"
```

## Go back to upstream's image

A chart that uses one of these images for its server can run upstream's instead. Set `image.repository` and `image.tag`, with the tag and digest you want:

```yaml
image:
  repository: ghcr.io/sooperset/mcp-atlassian
  tag: "0.25.2@sha256:323d53db44e865a498430425e7541d9e4dab629a90443c17816645f9cacc949b"
```
