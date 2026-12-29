---
name: release-chart
description: "Prepare a new version of an existing chart for release. Use when asked to release, bump, publish or ship a chart, bump the chart version or appVersion, update the image tag, change the mcp-common library, write the Artifact Hub changelog (artifacthub.io/changes) or mark a security fix. Decides the SemVer bump, rewrites the changelog annotation for this version only, updates the README, runs make ci and hands off. The maintainer merges; agents never tag, merge or publish."
license: Apache-2.0
compatibility: "Needs helm, helm-unittest, shellcheck, ruby and GnuPG on PATH. ct is optional. Needs the network access verify-upstream needs only when the image changes. Works in Claude Code and Codex."
---

# release-chart

Prepare a chart version, or the set that one change needs, as a normal change. The maintainer merges it and approves the
release; nothing here tags, merges or publishes. Read `AGENTS.md` first; it owns the
commands and git rules. Do the work in a git worktree of its own.

## Steps

1. **Decide the bump** in `charts/<name>/Chart.yaml` `version`. Any change under
   `charts/<name>/` needs a bump, because `ct` checks that the version increased. Never
   reuse a version. If the change touches the library or a file copied between charts, it
   needs more than one bump: see [Which charts a change bumps](#which-charts-a-change-bumps).
   - **Patch**: fixes, docs, tests and metadata inside the chart.
   - **Minor**: backwards-compatible additions to values or templates.
   - **Breaking** (a value renamed or removed, a default changed in a way that changes
     behaviour, a rendered resource renamed): while the chart is `0.y.z` bump the **minor**
     and call out the break in the changelog and the PR; from `1.0.0` bump the **major**.
2. **`appVersion` changes only with the default image.** To move a pinned server image or
   the `supergateway` image to a newer tag, run `verify-upstream` for that tag, then, on a
   tree with no uncommitted chart, release note or root `README.md` changes, run
   `bash scripts/update-chart-image.sh <repository> <tag> <digest>` with the tag and digest
   from its block. It moves the pin in every chart that uses it, bumps the versions and locks,
   and writes the changelogs, release notes, generated files and the `README.md` rows and
   version examples, or says why not and changes nothing. Read each line it prints, which names
   an old version or cites the image as its source, and edit it only after checking what it claims
   against the new one.
   For a security fix, add what step 3 asks for. A change it does not make, such as a new major
   version, is by hand: keep the pin by tag and digest, take `appVersion` from the tag (the
   `X.Y.Z` of an `X.Y.Z-r<N>` tag), bump the chart `version`, update `artifacthub.io/images`,
   edit a product chart's pin in its own `values.yaml`, never in a preset, and run
   `make sync-shared-chart-files`. Never change `appVersion` without the image, and never pick a tag from
   memory.
3. **Rewrite `artifacthub.io/changes` for this version only.** Replace the old entries;
   do not append to them. Use the structured form, one entry per change:

   ```yaml
   annotations:
     artifacthub.io/changes: |
       - kind: fixed
         description: Probe settings no longer conflict when the parent chart overrides the handler type
   ```

   The kinds are `added`, `changed`, `deprecated`, `removed`, `fixed` and `security`.
   Descriptions say what changed for the user, in one line, with no secret or internal
   detail. For a security fix also add a `kind: security` entry and set
   `artifacthub.io/containsSecurityUpdates: "true"` in the same annotations block, for this
   version only.
   Check that `artifacthub.io/signKey` gives the active public key's fingerprint and immutable
   URL. See [Helm signing key setup](../../../SECURITY.md#helm-provenance-setup).
4. **Write the release notes** in `docs/releases/<name>-<version>.md`, the text of the GitHub
   release. Write for users: highlights, upgrade steps and breaking changes. Claim only what
   the diff and your checks show. `make ci` fails without the file.
5. **Update the chart README** so the parameters table, where it has one, and the examples
   match `values.yaml`.
   READMEs are hand-written today, so check each changed value by hand. If the repository
   later generates them, this step changes.
6. **Update the other docs the change touches**: the notes template
   (`charts/mcp-common/templates/_notes.tpl`, a library change), and the chart's row in the
   root `README.md` table, which gives its version and image.
7. **Verify**: `make ci`; `make ct-lint` if `ct` is installed. Report anything not run.
   Do not run `make kind-test` unless the maintainer asked.
8. **Hand off** per `AGENTS.md`: stage and give the commit commands, or, when a PR was
   requested, commit signed on your own branch and open a draft PR. The PR body states the
   old and new version, the bump reason, and the `verify-upstream` block if the image
   changed. Use a conventional title with the chart as scope, such as
   `fix(<chart>): <what changed>` or `feat(<chart>): <what changed>`, first line under 72
   characters.
   A chart published for the first time gets a private GHCR package. Say so: after the release,
   only the maintainer makes it public, once, in the package's settings, then checks an anonymous
   `helm pull oci://ghcr.io/hmetcalfew/charts/<chart> --version <version>`.

## Which charts a change bumps

| Change | Bump |
|--------|------|
| A file that belongs to one chart alone, such as its README or tests | that chart |
| `values.yaml` of `github-mcp`, `perses-mcp` or `toolbox-mcp` | that chart, and `mcp-server`, whose preset is generated from it |
| `values.schema.json`, `files/mcp-check.js`, `.helmignore` or a template in `charts/mcp-server` | `mcp-server` and every product chart |
| Anything under `charts/mcp-common/`, or `charts/mcp-server/values.yaml` | the library and every chart built on it |

A new or changed value is in the last row, and also edits the schema.

## Changing the library

One PR carries all of it, so no chart version is ever packaged with two different libraries.

1. Make the change: templates in `charts/mcp-common/templates/`, defaults in
   `charts/mcp-server/values.yaml`. Then run `make sync-shared-chart-files`.
2. Raise `version` in `charts/mcp-common/Chart.yaml`, rewrite its `artifacthub.io/changes` and
   write `docs/releases/mcp-common-<version>.md`.
3. In **every** chart that depends on it, `mcp-server` and each `charts/*-mcp`:
   - set the dependency's `version` to the new library version;
   - run `helm dependency update charts/<chart>` and keep the new `Chart.lock`;
   - raise the chart's own `version`, rewrite its `artifacthub.io/changes` and write its
     release notes;
   - update its README and its row in the root `README.md`.
4. Run `make ci`. Helm refuses a stale pin, and the shared file check names what is out of step.

Run `helm dependency update` only for a chart whose pin changes: it rewrites `Chart.lock`,
which is a change to the chart. A new pin of `supergateway`, the default server image, or of
the `helm test` image, this repository's `helm-test-node`, is a library change. A new `helm test`
image also changes the `helm-test` entry in the `artifacthub.io/images` of `mcp-server` and each
product chart. `scripts/update-chart-image.sh` (step 2) does all of this.

## What happens after

The maintainer merges the PR. A merge that raises a chart version starts the Release Charts
workflow (`release.yaml`). Its run summary shows what will go out; it runs the full test
suite, then waits for the maintainer to approve the `release` environment. `sign-helm` signs
the chart, and chart-releaser publishes the archive and provenance to GitHub Releases
and updates the GitHub Pages index that Artifact Hub reads. `sign-oci` then puts the same
files on GHCR and signs the OCI manifest with Cosign. `verify` compares one version of each
chart that the Helm repository serves, the one just published or else the newest stable one,
with its release tag and installs the application charts on kind; it compares no other version.
It runs after publishing, so a failure there leaves the version public: tell the maintainer.
When two runs wait, the maintainer rejects the older and approves the newer; retries are in
CONTRIBUTING, "Publishing". Agents never tag, merge, publish, start that workflow, approve a PR
or edit the workflows to speed this up.

## Stop and ask when

- The change touches several charts and the bump level is unclear for one of them.
- The new image tag cannot be verified (`UNVERIFIED` in the `verify-upstream` block).
- `make ci` fails for a reason outside the chart.
- The only way to make a check pass is to weaken a test or skip a rule.
