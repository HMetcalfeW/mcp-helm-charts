## Summary

<!-- What does this PR do and why? -->

## Chart(s) affected

<!-- Name each chart this PR changes, or write "none". -->

## Type of change

- [ ] New chart
- [ ] Bug fix
- [ ] Enhancement to existing chart
- [ ] Library (`mcp-common`) change
- [ ] CI / tooling
- [ ] Documentation

## Checklist

- [ ] `make ci` passes
- [ ] Chart `version` bumped (SemVer) for each changed chart (if a chart changed)
- [ ] `artifacthub.io/changes` rewritten for this version (if a chart changed)
- [ ] Release notes in `docs/releases/<chart>-<version>.md` for each bumped chart
- [ ] Library change: every chart built on `mcp-common` has the new pin, `Chart.lock`, version and release notes
- [ ] No generated file edited by hand; `make sync-shared-chart-files` run if a source file changed
- [ ] Positive and negative tests for each behaviour change
- [ ] `charts/mcp-server/values.schema.json` updated (if values changed)
- [ ] No secrets in values examples, args, docs or commits
- [ ] Docs updated (chart README where one exists, NOTES, ROADMAP)
- [ ] Official image verified from upstream (new chart or image change)

## Upstream verification

<!-- New chart or image change: the image, tag, digest and the source URLs they were checked against. Otherwise write "n/a". -->

## Testing performed

<!-- Describe what you tested and how. Include kind test results if applicable. -->

## Breaking changes

<!-- If this is a breaking change, describe the impact and migration path. If none, write "None." -->
