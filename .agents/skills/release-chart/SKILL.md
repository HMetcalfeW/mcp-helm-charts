---
name: release-chart
description: "Prepare a new version of an existing chart for release. Use when asked to release, bump, publish or ship a chart, bump the chart version or appVersion, update the image tag, write the Artifact Hub changelog (artifacthub.io/changes) or mark a security fix. Decides the SemVer bump, rewrites the changelog annotation for this version only, updates the README, runs make ci and hands off. The maintainer merges; agents never tag, merge or publish."
license: Apache-2.0
compatibility: "Needs helm, helm-unittest, shellcheck and GnuPG on PATH. ct is optional. Needs the network access verify-upstream needs only when the image changes. Works in Claude Code and Codex."
---

# release-chart

Prepare one chart version as a normal change. The maintainer merges it and approves the
release; nothing here tags, merges or publishes. Read `AGENTS.md` first; it owns the
commands and git rules. Do the work in a git worktree of its own.

## Steps

1. **Decide the bump** in `charts/<name>/Chart.yaml` `version`. Any change under
   `charts/<name>/` needs a bump, because `ct` checks that the version increased. Never
   reuse a version.
   - **Patch**: fixes, docs, tests and metadata inside the chart.
   - **Minor**: backwards-compatible additions to values or templates.
   - **Breaking** (a value renamed or removed, a default changed in a way that changes
     behaviour, a rendered resource renamed): while the chart is `0.y.z` bump the **minor**
     and call out the break in the changelog and the PR; from `1.0.0` bump the **major**.
2. **`appVersion` changes only with the default image.** When the default `image.tag`
   changes, run `verify-upstream` for the new tag, take `appVersion` and the tag from its
   block, bump the chart `version` too, and update `artifacthub.io/images` if the chart
   has it. Never change `appVersion` without the image, and never pick a tag from memory.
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
5. **Update the chart README** so the parameters table and examples match `values.yaml`.
   READMEs are hand-written today, so check each changed value by hand. If the repository
   later generates them, this step changes.
6. **Update the other docs the change touches**: `NOTES.txt`, and the chart's line in the root
   `README.md` when the change alters what it says. If `ROADMAP.md` lists the chart, remove
   that entry when the chart is released.
7. **Verify**: `make ci`; `make ct-lint` if `ct` is installed. Report anything not run.
   Do not run `make kind-test` unless the maintainer asked.
8. **Hand off** per `AGENTS.md`: stage and give the commit commands, or, when a PR was
   requested, commit signed on your own branch and open a draft PR. The PR body states the
   old and new version, the bump reason, and the `verify-upstream` block if the image
   changed. Use a conventional title with the chart as scope, such as
   `fix(<chart>): <what changed>` or `feat(<chart>): <what changed>`, first line under 72
   characters.

## What happens after

The maintainer merges the PR. A merge that raises a chart version starts the Release Charts
workflow (`release.yaml`). Its run summary shows what will go out; it runs the full test
suite, then waits for the maintainer to approve the `release` environment. `sign-helm` signs
the chart, and chart-releaser publishes the archive and provenance to GitHub Releases
and updates the GitHub Pages index that Artifact Hub reads. `sign-oci` then puts the same
files on GHCR and signs the OCI manifest with Cosign. When two runs wait, the
maintainer rejects the older and approves the newer; retries are in CONTRIBUTING,
"Publishing". Agents never tag, merge, publish, start that workflow, approve a PR or edit
the workflows to speed this up.

## Stop and ask when

- The change touches several charts and the bump level is unclear for one of them.
- The new image tag cannot be verified (`UNVERIFIED` in the `verify-upstream` block).
- `make ci` fails for a reason outside the chart.
- The only way to make a check pass is to weaken a test or skip a rule.
