#!/usr/bin/env bash
# Tests for scripts/update-chart-image.sh, on copies of this repository's charts, release notes and
# README with made-up newer tags and dummy digests. Pins and versions are read from the tree, so an
# image update does not break them. UPDATE=/path runs them against another copy of the script, which
# must sit beside the scripts it calls.
# shellcheck disable=SC2016 # each row's change is eval'd inside its copy of the tree
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
script="${UPDATE:-$repo/scripts/update-chart-image.sh}"
# the server with a preset, and the one without, whose image is rebuilt under -r<N>
preset_chart="perses-mcp"
plain_chart="atlassian-mcp"
server=charts/mcp-server
jobs_at_once=6

tmp="$(mktemp -d "${TMPDIR:-/tmp}/test-update-chart-image.XXXXXX")"
trap 'chmod -R u+w "$tmp"; rm -rf "$tmp"' EXIT
mkdir "$tmp/failed" "$tmp/updated" "$tmp/scratch" "$tmp/nohelm" "$tmp/nothing" "$tmp/nogit"
real_helm="$(command -v helm)"
for tool in ruby git dirname uname; do ln -s "$(command -v "$tool")" "$tmp/nohelm/$tool"; done
ln -s "$(command -v ruby)" "$tmp/nogit/ruby"

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

commit() {
  git add -A
  git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -qm test
}

# the tree every case starts from, with tracked files that mention versions
base="$tmp/base"
mkdir "$base"
(cd "$repo" && git ls-files -z --cached --others --exclude-standard -- charts docs/releases README.md) |
  ruby -rfileutils -e 'from, to = ARGV
    STDIN.read.split("\0").each do |path|
      source = File.join(from, path)
      next unless File.symlink?(source) || File.file?(source)
      FileUtils.mkdir_p(File.dirname(File.join(to, path)))
      File.symlink?(source) ? File.symlink(File.readlink(source), File.join(to, path)) : FileUtils.cp(source, File.join(to, path))
    end' "$repo" "$base"
printf 'charts/*/charts/\n' >"$base/.gitignore"
# no chart starts with the security flag; one case below adds it
for file in "$base"/charts/*/Chart.yaml; do
  ruby -e 'text = File.read(ARGV[0]); File.write(ARGV[0], text.gsub(/^ +artifacthub\.io\/containsSecurityUpdates:.*\n/, ""))' "$file"
done

# value FILE KEY...: the value at those keys of a YAML file
value() {
  ruby -ryaml -rdate -e 'data = YAML.safe_load(File.read(ARGV.shift), permitted_classes: [Date, Time], aliases: true)
    puts ARGV.reduce(data) { |node, key| node[key =~ /\A\d+\z/ ? key.to_i : key] }' "$@"
}

# bump TAG patch|minor|major|older: a made-up tag of the same shape
bump() {
  ruby -e 'tag, level = ARGV
    v, *numbers, suffix = tag.match(/\A(v?)(\d+)\.(\d+)\.(\d+)(.*)\z/).captures
    major, minor, patch = numbers.map(&:to_i)
    case level
    when "patch" then patch += 1
    when "minor" then minor, patch = minor + 1, 0
    when "major" then major, minor, patch = major + 1, 0, 0
    else
      if patch > 0 then patch -= 1
      elsif minor > 0 then minor -= 1
      else major -= 1
      end
    end
    puts "#{v}#{major}.#{minor}.#{patch}#{suffix}"' "$@"
}

repository() { value "$base/charts/$1/values.yaml" image repository; }
pinned() { value "$base/charts/$1/values.yaml" image tag; }
version() { value "$base/charts/$1/Chart.yaml" version; }

perses="$(repository "$preset_chart")"
perses_tag="$(pinned "$preset_chart")"
perses_digest="${perses_tag#*@}"
perses_tag="${perses_tag%@*}"
atlas="$(repository "$plain_chart")"
atlas_tag="$(pinned "$plain_chart")"
atlas_digest="${atlas_tag#*@}"
atlas_tag="${atlas_tag%@*}"
gateway="$(repository mcp-server)"
gateway_tag="$(pinned mcp-server)"
gateway_digest="${gateway_tag#*@}"
gateway_tag="${gateway_tag%@*}"
new="sha256:$(printf '%064d' 7)" # an obviously dummy digest

library_value() { value "$base/$server/values.yaml" "$@"; }
test_repo="$(library_value helmTest image repository)"
test_tag="$(library_value helmTest image tag)"
test_digest="${test_tag#*@}"
test_tag="${test_tag%@*}"
test_version="${test_tag%-r*}"
atlas_version="${atlas_tag%-r*}"

# pin_as TAG: the plain chart pins TAG in place of its tag, with appVersion as that chart would have it, TAG
# without -r<N>; the README keeps what it says about the version alone
pin_as() {
  ruby -e 'repository, from, to, *paths = ARGV
    paths.each do |path|
      text = File.read(path, encoding: "UTF-8")
      text = text.gsub("#{repository}:#{from}") { "#{repository}:#{to}" }.gsub("#{from}@") { "#{to}@" }
                 .gsub(/^(appVersion: "?)[^"\n]+(?="?$)/) { $1 + to.sub(/-r[1-9]\d*\z/, "") }
      File.write(path, text)
    end' "$atlas" "$atlas_tag" "$1" README.md charts/"$plain_chart"/{Chart.yaml,values.yaml,README.md} \
    charts/"$plain_chart"/{ci,tests}/*.yaml
}

# share: supergateway is the helm test image too, so one image is mcp-server's and the test pod's
share() {
  ruby -e 'test, gateway = ARGV
    (test_repository, test_tag), (repository, tag) = [test, gateway].map { |ref| ref.split("@").first.split(":") }
    Dir.glob("charts/**/*.{yaml,md}").each do |path|
      next if File.symlink?(path)

      text = File.read(path, encoding: "UTF-8")
      moved = text.gsub(test) { gateway }
      if path.end_with?("/values.yaml")
        moved = moved.gsub(/repository: #{Regexp.escape(test_repository)}\n( +)tag: .*\n/) do
          "repository: #{repository}\n#{$1}tag: \"#{gateway.delete_prefix("#{repository}:")}\"\n"
        end
      end
      if path == "charts/mcp-server/Chart.yaml"
        moved = moved.sub("    - name: helm-test\n      image: #{gateway}\n", "")
      elsif path == "charts/mcp-server/README.md"
        moved = moved.sub(/^\| `helmTest\.image\..*$/) do |row|
          row.sub("`#{test_repository}`") { "`#{repository}`" }.sub("`#{test_tag}`") { "`#{tag}`" }
        end
      end
      File.write(path, moved) if moved != text
    end' "$test_repo:$test_tag@$test_digest" "$gateway:$gateway_tag@$gateway_digest"
}

# one tracked file outside the charts and one comment in a lock file, both naming the old version
number="${perses_tag#v}"
printf '%s\n' "v$number here" "ends with $number." "1$number" "${number}1" "$number.1" >"$base/mentions.md"
echo "# $number" >>"$base/charts/$preset_chart/Chart.lock"
echo "# seen with $number" >>"$base/charts/$preset_chart/Chart.yaml"
mkdir "$base/scripts"
printf '# %s %s %s\n' "$number" "$atlas_tag" "${gateway_tag%%-*}" >"$base/scripts/test-inputs.sh"

# Full references with another digest: the chart's repository, also behind a registry, moves to the
# new tag; another repository and a comment stay. In a block of comment lines that gives the pinned
# digest alone the tag named for the repository moves too; in a block that does not, it stays.
other="$(printf 'b%.0s' {1..64})"
# references CHART REPOSITORY TAG DIGEST
references() {
  local ref="$2:$3@sha256:$other"
  cat >>"$base/charts/$1/ci/install-values.yaml" <<REFS
fixtureReferences:
  - $ref
  - mirror.example.com:5000/$ref
  - registry.example.com/$ref
  - localhost/$ref
  - other/$ref # stays
  - x$ref # stays
  - registry.example.com/path/$ref # stays
# stays: $ref
# moves: the image is $2:$3,
#   moves: also mirror.example.com:5000/$2:$3 and $2:$3.
# stays: $2:$3-alpine, $2:$3.1, $2:${3}0, other/$2:$3 and x$2:$3
# moves: source:
#   $4
fixtureNoDigest: 1
# stays: $2:$3 in a block with no digest
fixtureFullReference: 2
# stays: $2:$3 in a block whose only digest is part of a reference
# moves: $2:$3@$4
REFS
}
references "$preset_chart" "$perses" "$perses_tag" "$perses_digest"
references "$plain_chart" "$atlas" "$atlas_tag" "$atlas_digest"
references mcp-server "$gateway" "$gateway_tag" "$gateway_digest"

# Mentions of a chart's own version in its README and the root one. "moves" lines follow the release,
# "stays listed" lines are for the reader, and the others are neither.
url=https://github.com/HMetcalfeW/mcp-helm-charts
raw=https://raw.githubusercontent.com/HMetcalfeW/mcp-helm-charts
# own_mentions CHART [REFERENCE]
own_mentions() {
  local v
  v="$(value "$base/charts/$1/Chart.yaml" version)"
  cat >>"$base/charts/$1/README.md" <<MENTIONS

## Fixture

moves: \`helm pull x --version $v --untar\`
moves: run it with --version $v.
moves: [a]($url/blob/$1-$v/README.md) and $raw/$1-$v/charts/x.yaml
${2:+moves: \`$2\`}
stays listed: this chart is $v.
stays listed: https://github.com/other/repository/blob/$1-$v/README.md
stays listed: $url/releases/download/x/$1-$v.tgz
stays listed: --version $v-rc.1
stays: --version ${v}1, --version $v.1 and --version 10.$v

\`\`\`bash
# Upgrading: a comment in a code block is no heading
\`\`\`

stays listed: after the code block, $v.

## Upgrading to the fixture

stays unlisted: the note names $v.

### From $v

stays unlisted: still $v.

## After the notes

stays listed: $v again.
MENTIONS
}
own_mentions "$preset_chart" "$perses:$perses_tag@$perses_digest"
own_mentions "$plain_chart" "$atlas:$atlas_tag@$atlas_digest"
own_mentions mcp-server "$gateway:$gateway_tag@$gateway_digest"
own_mentions mcp-common
{
  printf '\n## Fixture\n\n'
  for name in "$plain_chart" "$preset_chart"; do
    printf '```bash\nchart=%s\nversion=%s\n```\n\n' "$name" "$(value "$base/charts/$name/Chart.yaml" version)"
  done
  # a longer version than the chart's, which is another one
  printf '```bash\nchart=%s\nversion=%s-rc.1\n```\n\n' "$plain_chart" "$(value "$base/charts/$plain_chart/Chart.yaml" version)"
  for name in "$plain_chart" "$preset_chart" mcp-server; do
    v="$(value "$base/charts/$name/Chart.yaml" version)"
    printf 'stays listed: the current version of a chart is %s.\n' "$v"
    printf '\n## Upgrading\n\nstays unlisted: %s\n\n## Done\n\n' "$v"
  done
} >>"$base/README.md"
(cd "$base" && git init -q && commit)

throttle() {
  while (($(jobs -rp | wc -l) >= jobs_at_once)); do sleep 0.1; done
}

fail() { echo "FAIL $*" >>"$tmp/failed/$case_name"; }

# every file, link and directory of a tree, and what git sees in it
snapshot() {
  (cd "$1" && {
    find . -path ./.git -prune -o -type f -exec cksum {} +
    find . -path ./.git -prune -o ! -type f -print
    git status --porcelain --ignored --untracked-files=all
  } | sort) 2>&1
}

# and names the version without its date in a comment and in its README
rebuilt() {
  pin_as "$1"
  echo "# $atlas_version itself is rebuilt daily" >>"charts/$plain_chart/values.yaml"
  echo "The server is $atlas_version." >>"charts/$plain_chart/README.md"
}

gateway_version="${gateway_tag%%-*}"
# retag_gateway TAG: every chart pins TAG in place of supergateway's tag
retag_gateway() {
  ruby -e 'repository, from, to = ARGV
    Dir.glob(["charts/**/*.{yaml,md}", "README.md"]).each do |path|
      next if File.symlink?(path)

      text = File.read(path, encoding: "UTF-8")
      moved = text.gsub("#{repository}:#{from}") { "#{repository}:#{to}" }.gsub("#{from}@") { "#{to}@" }
                  .gsub("`#{from}` pinned") { "`#{to}` pinned" }
      File.write(path, moved) if moved != text
    end' "$gateway" "$gateway_tag" "$1"
}

# ── Refusals ─────────────────────────────────────────────────────────────────
rows=0

# refuse WANT CHANGE ARG...: apply CHANGE to a copy of the tree, run the script on it with ARGs and
# ROOT, and expect a failure that says WANT and leaves every byte as it was. Set run_path to run with
# another PATH, run_root for another ROOT and no_git for a copy without .git.
refuse() {
  rows=$((rows + 1))
  throttle
  refuse_case "$@" &
}

refuse_case() {
  local want="$1" change="$2" dir root before out got=0
  shift 2
  case_name="row$rows"
  dir="$tmp/$case_name"
  cp -R "$base" "$dir"
  cd "$dir"
  if ! eval "$change" >/dev/null 2>&1; then fail "the change '$change' failed"; fi
  if [[ -n ${no_git:-} ]]; then rm -rf .git; fi
  before="$(snapshot "$dir")"
  root="${run_root-$dir}"
  out="$(PATH="${run_path:-$PATH}" TMPDIR="$tmp/scratch" "$BASH" "$script" "$@" ${root:+"$root"} 2>&1)" || got=$?
  if [[ $got != 1 || $out != *"$want"* ]]; then fail "'$change' $*: want '$want', got $got: $out"; fi
  if [[ $out == *"$tmp"* ]]; then fail "'$change' $*: names a temporary path: $out"; fi
  if [[ $before != "$(snapshot "$dir")" ]]; then fail "'$change' $*: the tree changed"; fi
}

# edit FILE OLD NEW: replace every OLD, which must be there, so no row passes on a change that did nothing
edit() {
  ruby -e 'path, old, new = ARGV; text = File.read(path); abort "#{path}: no #{old}" unless text.include?(old)
           File.write(path, text.gsub(old) { new })' "$@"
}

# commit_edit FILE OLD NEW
commit_edit() { edit "$@" && commit; }

preset_args=("$perses" "$(bump "$perses_tag" patch)" "$new")
plain_args=("$atlas" "$(bump "$atlas_tag" patch)" "$new")
gateway_args=("$gateway" "$(bump "$gateway_tag" patch)" "$new")
test_args=("$test_repo" "$(bump "$test_tag" patch)" "$new")
perses_chart=charts/$preset_chart
atlas_chart=charts/$plain_chart

# arguments
run_root='' refuse 'usage:' ':' "$perses" "$perses_tag"
refuse 'usage:' ':' "${preset_args[@]}" extra
run_path="$tmp/nothing" refuse 'ruby not found' ':' "${preset_args[@]}"
run_path="$tmp/nogit" refuse 'git not found' ':' "${preset_args[@]}"
refuse 'is not an image repository' ':' "$perses:1" "$(bump "$perses_tag" patch)" "$new"
for digest in "${new%0*}" "sha256:$(printf '%64s' '' | tr ' ' A)" "${new#sha256:}" "sha512:${new#sha256:}" "${new}0"; do
  refuse 'must be sha256: and 64 lower-case hex' ':' "$perses" "$(bump "$perses_tag" patch)" "$digest"
done

# ROOT and the state of the tree
run_root=/nonexistent refuse 'not a directory' ':' "${preset_args[@]}"
no_git=1 refuse 'not a git repository' ':' "${preset_args[@]}"
run_root=charts refuse 'not the top of a git work tree' ':' "${preset_args[@]}"
refuse 'uncommitted changes' 'echo x >>charts/mcp-server/README.md' "${preset_args[@]}"
refuse 'uncommitted changes' 'echo x >charts/new.yaml' "${preset_args[@]}"
refuse 'uncommitted changes' 'echo x >>charts/mcp-server/README.md; git add -A' "${preset_args[@]}"
refuse 'uncommitted changes' 'echo x >docs/releases/new.md' "${preset_args[@]}"
refuse 'uncommitted changes' 'git config status.showUntrackedFiles no; echo x >docs/releases/new.md' "${preset_args[@]}"
refuse 'uncommitted changes' 'echo x >>README.md' "${preset_args[@]}"

# the charts
refuse 'charts/mcp-common/Chart.yaml: missing' 'rm charts/mcp-common/Chart.yaml; commit' "${preset_args[@]}"
refuse "$atlas_chart/Chart.yaml: name must be $plain_chart" \
  "commit_edit $atlas_chart/Chart.yaml 'name: $plain_chart' 'name: other'" "${preset_args[@]}"

# the current pin
refuse 'is not pinned by any chart' ':' registry.example.com/none 1.0.1 "$new"
two='has two different pins'
refuse "$two" "commit_edit $atlas_chart/Chart.yaml '$test_tag@$test_digest' '$test_tag@${new%1}2'" \
  "${test_args[@]}"
refuse "$two" "commit_edit $atlas_chart/Chart.yaml '$test_repo:$test_tag@$test_digest' '$test_repo:$test_tag'" \
  "${test_args[@]}"
refuse "$two" "commit_edit $server/Chart.yaml '$gateway_tag@$gateway_digest' '$gateway_tag@${new%7}2'" \
  "${gateway_args[@]}"
refuse "$two" "commit_edit $server/values.yaml '$gateway_tag@$gateway_digest' '$gateway_tag@${new%1}2'" \
  "${gateway_args[@]}"
refuse "$two" "commit_edit $atlas_chart/values.yaml '$atlas_tag@' '$(bump "$atlas_tag" older)@'" "${plain_args[@]}"
refuse 'is not a version this script reads' \
  "edit $atlas_chart/values.yaml '$atlas_tag@' 'main@' && commit_edit $atlas_chart/Chart.yaml ':$atlas_tag@' ':main@'" \
  "${plain_args[@]}"
refuse 'has no sha256 digest' \
  "edit $atlas_chart/values.yaml '@$atlas_digest' '' && commit_edit $atlas_chart/Chart.yaml '@$atlas_digest' ''" \
  "${plain_args[@]}"
refuse 'cannot be read as YAML' 'echo "name: [x" >'"$atlas_chart/Chart.yaml; commit" "${plain_args[@]}"

# the new tag
shape='does not have the shape'
next="$(bump "$perses_tag" patch)"
refuse "$shape" ':' "$perses" "${next#v}" "$new"
refuse "$shape" ':' "$atlas" "v$(bump "$atlas_tag" patch)" "$new"
refuse "$shape" ':' "$gateway" "$(bump "${gateway_tag%%-*}" patch)" "$new"
refuse "$shape" ':' "$gateway" "$(bump "${gateway_tag%%-*}" patch)-alpine" "$new"
refuse "$shape" ':' "$perses" "$next-rc1" "$new"
refuse "$shape" ':' "$perses" "${next%.*}" "$new"
refuse "$shape" ':' "$perses" "$next.1" "$new"
refuse "$shape" ':' "$perses" "${next%.*}.0${next##*.}" "$new"
refuse "$shape" ':' "$perses" latest "$new"
refuse 'is not newer' ':' "$perses" "$perses_tag" "$new"
refuse 'is not newer' ':' "$perses" "$(bump "$perses_tag" older)" "$new"
refuse 'is not newer' \
  "edit $atlas_chart/values.yaml '$atlas_tag@' '2.0.0@' && edit $atlas_chart/Chart.yaml ':$atlas_tag@' ':2.0.0@' \
   && commit_edit $atlas_chart/Chart.yaml '\"$atlas_version\"' '\"2.0.0\"'" "$atlas" 1.9.9 "$new"
refuse 'is a new major version' ':' "$perses" "$(bump "$perses_tag" major)" "$new"
refuse 'is the digest already pinned' ':' "$perses" "$next" "$perses_digest"

# a pin with the date of a build
on_date="$atlas_version-2026-12-28"
next_atlas="$(bump "$atlas_version" patch)"
# the date alone makes no newer tag
for date in 2026-12-29 2027-01-31 2026-01-01; do
  refuse 'is not newer' "pin_as $on_date; commit" "$atlas" "$atlas_version-$date" "$new"
done
refuse 'is not newer' "pin_as $on_date; commit" "$atlas" "$(bump "$atlas_version" older)-2027-01-02" "$new"
refuse 'is a new major version' "pin_as $on_date; commit" "$atlas" "$(bump "$atlas_version" major)-2027-01-02" "$new"
refuse 'is the digest already pinned' "pin_as $on_date; commit" "$atlas" "$next_atlas-2027-01-02" "$atlas_digest"
# from dated to undated and back
for tag in "$next_atlas" "$next_atlas-r1" "$next_atlas-uvx" "v$next_atlas-2027-01-02" "$next_atlas-20270102" \
  "$next_atlas-2027-13-01" "$next_atlas-2027-00-01" "$next_atlas-2027-01-00" "$next_atlas-2027-01-32" \
  "$next_atlas-2027-01-02-r1"; do
  refuse "$shape" "pin_as $on_date; commit" "$atlas" "$tag" "$new"
done
refuse "$shape" ':' "$atlas" "$next_atlas-2027-01-02" "$new"
refuse "$shape" ':' "$gateway" "$(bump "${gateway_tag%%-*}" patch)-2027-01-02" "$new"
# what only looks like a date is a suffix like any other, which has to be the same
for suffix in 20261228 2026-13-01 2026-12-28-r1; do
  refuse "$shape" "pin_as $atlas_version-$suffix; commit" "$atlas" "$next_atlas-2027-01-02" "$new"
done
refuse "$shape" "pin_as $atlas_version-20261228; commit" "$atlas" "$next_atlas-20270102" "$new"

# a pin with the number of a rebuild, -r<N>: N counts as a number, so r10 is after r9
rebuild="$atlas_version-r9"
for tag in "$atlas_version-r8" "$rebuild" "$(bump "$atlas_version" older)-r10"; do
  refuse 'is not newer' "pin_as $rebuild; commit" "$atlas" "$tag" "$new"
done
refuse 'is not newer' "pin_as $atlas_version-r10; commit" "$atlas" "$rebuild" "$new"
refuse 'is a new major version' "pin_as $rebuild; commit" "$atlas" "$(bump "$atlas_version" major)-r1" "$new"
refuse 'is the digest already pinned' "pin_as $rebuild; commit" "$atlas" "$atlas_version-r10" "$atlas_digest"
for tag in "$next_atlas" "$atlas_version" "$next_atlas-r" "$next_atlas-r0" "$next_atlas-r01" "$next_atlas-rc1" \
  "$next_atlas-uvx" "$next_atlas-2027-01-02" "v$next_atlas-r1" "$next_atlas-r1.1" "$next_atlas-r1-uvx"; do
  refuse "$shape" "pin_as $rebuild; commit" "$atlas" "$tag" "$new"
done
# and no pin of another shape follows one
refuse "$shape" "pin_as $atlas_version; commit" "$atlas" "$atlas_version-r1" "$new"
refuse "$shape" ':' "$perses" "$(bump "$perses_tag" patch)-r1" "$new"
refuse "$shape" ':' "$gateway" "$(bump "$gateway_version" patch)-r1" "$new"
for suffix in r r0 r01 rc1; do
  refuse "$shape" "pin_as $atlas_version-$suffix; commit" "$atlas" "$next_atlas-r1" "$new"
done
# appVersion is the version without -r<N>; on mcp-server, whose appVersion only this script checks
r9="$gateway_version-r9"
refuse "appVersion \"$r9\" is not the version of $r9" \
  "retag_gateway $r9 && commit_edit $server/Chart.yaml 'appVersion: \"$gateway_version\"' 'appVersion: \"$r9\"'" \
  "$gateway" "$gateway_version-r10" "$new"
# the helm test image, which no chart runs as its server, refuses as a server image does
refuse 'is not newer' ':' "$test_repo" "$test_tag" "$new"
refuse "$shape" ':' "$test_repo" "$(bump "$test_version" patch)" "$new"
refuse 'is a new major version' ':' "$test_repo" "$(bump "$test_tag" major)" "$new"

# what has to be written
refuse 'already exists' "echo x >docs/releases/$preset_chart-$(bump "$(version "$preset_chart")" patch).md; commit" \
  "${preset_args[@]}"
refuse 'already exists' "echo x >docs/releases/mcp-server-$(bump "$(version mcp-server)" patch).md; commit" \
  "${preset_args[@]}"
refuse 'names its upstream repository' \
  "commit_edit $perses_chart/Chart.yaml '  - https://github.com/$(value "$base/$perses_chart/Chart.yaml" home | cut -d/ -f4-)' ''" \
  "${preset_args[@]}"
refuse 'mcp-common/Chart.yaml: no home' "commit_edit charts/mcp-common/Chart.yaml 'home:' 'other:'" "${preset_args[@]}"
refuse 'found 0 of an artifacthub.io/changes block' \
  "commit_edit $atlas_chart/Chart.yaml 'artifacthub.io/changes:' 'artifacthub.io/other:'" "${plain_args[@]}"
own="$(version "$plain_chart")"
refuse 'is not x.y.z' "commit_edit $atlas_chart/Chart.yaml \$'\\nversion: $own' \$'\\nversion: $own-rc1'" "${plain_args[@]}"
refuse 'appVersion "other" is not the version of' \
  "commit_edit $server/Chart.yaml 'appVersion: \"$(value "$base/$server/Chart.yaml" appVersion)\"' 'appVersion: other'" \
  "${gateway_args[@]}"
refuse "a table row for $plain_chart" "commit_edit README.md '| [\`$plain_chart\`]' '| [$plain_chart]'" \
  "${plain_args[@]}"
refuse "version $(version "$plain_chart") in the row of $plain_chart" \
  "row=\$(grep '^| \[\`$plain_chart\`\]' README.md) && commit_edit README.md \"\$row\" \"\${row% | * |} | 9.9.9 |\"" \
  "${plain_args[@]}"
refuse 'no parameter table row states' \
  "commit_edit $server/README.md '\`${gateway_tag}\` pinned' 'pinned'" "${gateway_args[@]}"

# the old digest where the script does not replace it
left='the old digest is still in'
refuse "$left $atlas_chart/README.md" "echo '$atlas_digest' >>$atlas_chart/README.md; commit" "${plain_args[@]}"
refuse "$left charts/mcp-common/templates/_helpers.tpl" \
  "echo '{{/* $atlas_digest */}}' >>charts/mcp-common/templates/_helpers.tpl; commit" "${plain_args[@]}"
for line in "image: other:1.0.0@$atlas_digest" "digest: $atlas_digest" "# other:1.0.0@$atlas_digest" \
  "image: other:$atlas_tag@$atlas_digest" "image: other/$atlas:$atlas_tag@$atlas_digest" \
  "# other/$atlas:$atlas_tag@$atlas_digest"; do
  refuse "$left $server/ci/native-values.yaml" "echo '$line' >>$server/ci/native-values.yaml; commit" "${plain_args[@]}"
done
# the library's files are not edited, a full reference in one of them included
refuse 'the old digest is still in charts/mcp-common/README.md' \
  "echo 'image: $atlas:$atlas_tag@$atlas_digest' >>charts/mcp-common/README.md; commit" "${plain_args[@]}"

# a step that fails half-way
# a generated file already out of step, in a chart this update would otherwise leave alone
refuse 'sync-shared-chart-files.sh failed' "echo '// x' >>$perses_chart/files/mcp-check.js; commit" "${plain_args[@]}"
refuse 'update-chart-image: Errno::ENOENT' 'rm README.md; commit' "${plain_args[@]}"
refuse 'check-release-notes.sh failed' "rm docs/releases/toolbox-mcp-*.md; commit" "${plain_args[@]}"
run_path="$tmp/nohelm" refuse 'helm not found' ':' "${gateway_args[@]}"

# stub NAME LINE...: a helm on its own PATH
stub() {
  mkdir "$tmp/$1"
  printf '%s\n' '#!/bin/sh' "${@:2}" >"$tmp/$1/helm"
  chmod +x "$tmp/$1/helm"
}
stub broken 'echo "no such luck" >&2' 'exit 1'
stub idle 'exit 0'
# the real helm, and a stray template in one product chart it updated
stub stray "\"$real_helm\" \"\$@\" || exit 1" 'case "$3" in *-mcp) echo "kind: Pod" >"$3/templates/stray.yaml" ;; esac'
run_path="$tmp/broken:$PATH" refuse 'no such luck' ':' "${gateway_args[@]}"
run_path="$tmp/idle:$PATH" refuse 'helm did not lock mcp-common' ':' "${gateway_args[@]}"
run_path="$tmp/stray:$PATH" refuse 'templates/stray.yaml: extra' ':' "${gateway_args[@]}"
# a write that fails after others succeeded puts them back (root writes anywhere, so not there)
if ((EUID != 0)); then
  refuse 'could not write the result' 'chmod a-w docs/releases' "${preset_args[@]}"
  refuse 'could not write the result' "chmod a-w $perses_chart/values.yaml" "${preset_args[@]}"
fi

# same WANT CHANGE ARG...: two runs, on two copies and a second apart, refuse with the same bytes,
# which match the pattern WANT
same() {
  rows=$((rows + 1))
  throttle
  same_case "$@" &
}

same_case() {
  local want="$1" change="$2" n dir got first='' second=''
  shift 2
  case_name="row$rows"
  for n in a b; do
    dir="$tmp/$case_name$n"
    cp -R "$base" "$dir"
    if ! (cd "$dir" && eval "$change") >/dev/null 2>&1; then fail "the change '$change' failed"; fi
    got=0
    PATH="${run_path:-$PATH}" TMPDIR="$tmp/scratch" "$BASH" "$script" "$@" "$dir" >/dev/null 2>"$dir.err" || got=$?
    if [[ $got != 1 ]]; then fail "'$change' $*: exit $got"; fi
    sleep 1
  done
  first="$(cat "$tmp/${case_name}a.err")"
  second="$(cat "$tmp/${case_name}b.err")"
  if [[ $first != "$second" ]]; then fail "'$change' $*: two runs differ: $first / $second"; fi
  # shellcheck disable=SC2053 # WANT is a pattern
  if [[ $first != $want ]]; then fail "'$change' $*: want '$want', got: $first"; fi
}

# a tool that fails inside the temporary copy, naming its paths, the time and names of its own
stub noisy 'echo "Error: open $3/Chart.yaml: boom"' \
  'echo "in $(cd "$3" && pwd -P)/tmpcharts-$$/x.tgz" >&2' \
  'echo "time=$(date +%Y-%m-%dT%H:%M:%S.000+00:00) $(date "+%Y/%m/%d %H:%M:%S") $(date +%s)" >&2' \
  'echo "cache ${TMPDIR:-/tmp}/helm-$$/index after 0.$$s at 0xc000$$00" >&2' \
  'exit 1'
first_chart="$(cd "$base/charts" && printf '%s\n' * | grep -v '^mcp-common$' | head -1)"
run_path="$tmp/noisy:$PATH" same "update-chart-image: helm dependency update of charts/$first_chart failed
Error: open charts/$first_chart/Chart.yaml: boom
in charts/$first_chart/tmpcharts/x.tgz
time=<time> <time> <time>
cache <tmp> after <time> at 0x?: nothing changed" ':' "${gateway_args[@]}"
same "update-chart-image: sync-shared-chart-files.sh failed
charts/$preset_chart/files/mcp-check.js: *: nothing changed" \
  "echo '// x' >>$perses_chart/files/mcp-check.js; commit" "${plain_args[@]}"
same 'update-chart-image: Errno::ENOENT: * - README.md: nothing changed' 'rm README.md; commit' "${plain_args[@]}"
if ((EUID != 0)); then
  same 'update-chart-image: could not write the result: * - docs/releases/*.md: nothing changed' \
    'chmod a-w docs/releases' "${preset_args[@]}"
fi
wait

# ── Updates ──────────────────────────────────────────────────────────────────
cat >"$tmp/verify.rb" <<'RUBY'
# encoding: utf-8
# verify.rb BEFORE AFTER LIST REPOSITORY OLDTAG OLDDIGEST NEWTAG NEWDIGEST CHART=LEVEL,...
require 'yaml'
require 'date'
before, after, list, repo, old_tag, old_digest, new_tag, new_digest, moved = ARGV
@failed = []
def check(ok, what)
  @failed << what unless ok
end

def load(root, path)
  YAML.safe_load(File.read(File.join(root, path)), permitted_classes: [Date, Time], aliases: true)
end

def files(root)
  Dir.chdir(root) do
    Dir.glob('**/*', File::FNM_DOTMATCH).reject do |path|
      path.start_with?('.git') || File.symlink?(path) || !File.file?(path) || path =~ %r{\Acharts/[^/]+/charts/}
    end.sort
  end
end

def bump(version, level)
  major, minor, patch = version.split('.').map(&:to_i)
  level == 'minor' ? "#{major}.#{minor + 1}.0" : "#{major}.#{minor}.#{patch + 1}"
end

moved = moved.split(',').map { |pair| pair.split('=') }.to_h
versions = moved.map do |name, level|
  old = load(before, "charts/#{name}/Chart.yaml")['version']
  [name, [old, bump(old, level)]]
end.to_h
library = versions['mcp-common']
from = "#{repo}:#{old_tag}"
to = "#{repo}:#{new_tag}"
pin = ["#{old_tag}@#{old_digest}", "#{new_tag}@#{new_digest}"]
# a higher -r<N> of the same version
version_of = ->(tag) { tag.sub(/-r[1-9]\d*\z/, '') }
rebuilt = old_tag != version_of.call(old_tag) && version_of.call(old_tag) == version_of.call(new_tag)
gateway = load(before, 'charts/mcp-server/values.yaml')
owners = Dir.glob("#{before}/charts/*/values.yaml").map { |path| path.split('/')[-2] }
            .reject { |name| name == 'mcp-common' }
            .select { |name| load(before, "charts/#{name}/values.yaml")['image'].to_h['repository'] == repo }
tests = gateway['helmTest']['image']['repository'] == repo
# whether the image is the default server image of the library
default = owners.include?('mcp-server')
kinds = ->(helm_test) { [('server' if default), (helm_test if tests)].compact.join(' and ') }

pinned = files(before).select do |path|
  text = File.binread(File.join(before, path))
  text.include?(old_digest) || (path =~ %r{\Acharts/(?!mcp-common/)} && text.include?("#{from}@sha256:"))
end
chart_files = moved.keys.map { |name| "charts/#{name}/Chart.yaml" }
locks = library ? (moved.keys - ['mcp-common']).map { |name| "charts/#{name}/Chart.lock" } : []
notes = versions.map { |name, (_, new)| "docs/releases/#{name}-#{new}.md" }
home = load(before, 'charts/mcp-common/Chart.yaml')['home']
raw = home.sub('github.com', 'raw.githubusercontent.com')

# what a hand-written or generated file holds after the move; lines that say "stays" do not change.
# In a block of comment lines with the old digest alone, the reference without a digest moves too.
retagged = []
edited = lambda do |path|
  text = File.read(File.join(before, path), encoding: 'UTF-8')
  if pinned.include?(path)
    at = 0
    text = text.lines.chunk { |line| line.lstrip.start_with?('#') }.flat_map do |comment, block|
      sourced = comment && path.end_with?('.yaml') && block.any? { |line| line =~ /(?<!@)#{old_digest}/ }
      block.map do |line|
        at += 1
        next line if line.include?('stays')

        line = line.gsub(pin[0], pin[1]).gsub("#{from}@sha256:", "#{to}@sha256:").gsub(old_digest, new_digest)
        next line unless sourced && line.include?(from)

        line = line.gsub(from, to)
        retagged |= ["#{path}:#{at}: #{line.strip}"] unless path.include?('/presets/')
        line
      end
    end.join
  end
  versions.each do |name, (old, new)|
    if path == "charts/#{name}/README.md"
      text = text.gsub(/--version #{Regexp.escape(old)}(?=[ `]|\.\s)/, "--version #{new}")
                 .gsub("#{home}/blob/#{name}-#{old}/", "#{home}/blob/#{name}-#{new}/")
                 .gsub("#{raw}/#{name}-#{old}/", "#{raw}/#{name}-#{new}/")
    elsif path == 'README.md'
      text = text.gsub("chart=#{name}\nversion=#{old}\n", "chart=#{name}\nversion=#{new}\n")
      text = text.lines.map do |line|
        next line unless line.start_with?("| [`#{name}`]")

        cells = line.chomp.split('|', -1)
        cells[3] = cells[3].sub("`#{from}`", "`#{to}`")
        cells[-2] = " #{new} "
        "#{cells.join('|')}\n"
      end.join
    end
  end
  if library && path == 'charts/mcp-server/README.md'
    rows = [default, tests].count(true)
    check text.scan("`#{old_tag}` pinned by digest").size == rows, "#{path}: parameter rows: update this test"
    text = text.gsub("`#{old_tag}` pinned by digest", "`#{new_tag}` pinned by digest")
  end
  text
end

others = files(before).reject { |path| chart_files.include?(path) || path.end_with?('Chart.lock') }
rewritten = others.reject { |path| File.binread(File.join(before, path)) == edited.call(path).b }
expected = (rewritten + chart_files + locks + notes).uniq

changed = files(after).reject do |path|
  File.file?(File.join(before, path)) && File.binread(File.join(before, path)) == File.binread(File.join(after, path))
end
check changed == expected.sort, "changed files\n  got  #{changed}\n  want #{expected.sort}"
check((files(before) - files(after)).empty?, "removed files #{files(before) - files(after)}")
check files(after).none? { |path| path.start_with?('charts/') && File.binread(File.join(after, path)).include?(old_digest.split(':').last) },
      'the old digest is left under charts/'

# every other file: only what the move means
rewritten.each do |path|
  got = File.read(File.join(after, path), encoding: 'UTF-8')
  want = edited.call(path)
  check got == want, "#{path}: #{(got.lines - want.lines).first(5)} instead of #{(want.lines - got.lines).first(5)}"
end

roles = {}
versions.each do |name, (old, new)|
  path = "charts/#{name}/Chart.yaml"
  was = load(before, path)
  now = load(after, path)
  server = owners.include?(name)
  test = !library.nil? && tests && name != 'mcp-common'
  preset = name == 'mcp-server' && pinned.include?("charts/mcp-server/presets/#{repo == gateway['image']['repository'] ? 'none' : moved.keys.find { |n| owners.include?(n) }.to_s.chomp('-mcp')}.yaml")
  roles[name] = [server, test, preset]
  preset_name = moved.keys.find { |n| owners.include?(n) }.to_s.chomp('-mcp')

  changes = []
  if name == 'mcp-common'
    changes << "The default #{kinds.call('helm test')} image is updated from #{from} to #{new_tag}, pinned by digest."
  else
    if server && name == 'mcp-server'
      also = test ? ' The helm test pod uses it too.' : ''
      changes << "The default image is updated from #{from} to #{new_tag}, pinned by digest.#{also}"
    elsif server
      changes << "The server image is updated from #{from} to #{new_tag}, pinned by digest."
    elsif test
      changes << "The helm test image is updated from #{from} to #{new_tag}. The server image is unchanged."
    end
    changes << "The image of the #{preset_name} preset is updated from #{from} to #{new_tag}, pinned by digest." if preset
    changes << "Built on mcp-common #{library[1]}, up from #{library[0]}." if library
  end
  got = YAML.safe_load(now['annotations']['artifacthub.io/changes'])
  check got == changes.map { |text| { 'kind' => 'changed', 'description' => text } }, "#{path}: changes #{got}"

  want = Marshal.load(Marshal.dump(was))
  want['version'] = new
  if server
    want['appVersion'] = new_tag == version_of.call(new_tag) ? new_tag[0, was['appVersion'].length] : version_of.call(new_tag)
  end
  want['dependencies'][0]['version'] = library[1] if library && name != 'mcp-common'
  want['annotations']['artifacthub.io/images'] = was['annotations']['artifacthub.io/images']&.gsub(pin[0], pin[1])
  want['annotations'].delete('artifacthub.io/images') unless was['annotations']['artifacthub.io/images']
  want['annotations'].delete('artifacthub.io/containsSecurityUpdates')
  want['annotations']['artifacthub.io/changes'] = now['annotations']['artifacthub.io/changes']
  check now == want, "#{path}: got #{now}\n  want #{want}"

  # comments, quotes and layout outside the changelog stay
  texts = [before, after].map do |root|
    File.read(File.join(root, path)).sub(/^ +artifacthub\.io\/changes: \|\n(?: {4,}.*\n)*/, '')
        .gsub(/^ +artifacthub\.io\/containsSecurityUpdates:.*\n/, '').lines
  end
  strip = ->(line) { line.sub(/\A(\s*(?:version|appVersion|image):\s*"?)[^"\s]+/, '\1') }
  check texts[0].map(&strip) == texts[1].map(&strip), "#{path}: a line changed beyond its value"

  next unless library && name != 'mcp-common'

  lock = load(after, "charts/#{name}/Chart.lock")
  check lock['dependencies'] == [{ 'name' => 'mcp-common', 'repository' => 'file://../mcp-common', 'version' => library[1] }],
        "charts/#{name}/Chart.lock: #{lock}"
end

# release notes
unless owners.empty?
  upstream = load(before, "charts/#{owners.first}/Chart.yaml")['sources'].find { |u| u != home && u.include?('github.com') }
end
link = upstream && "[#{upstream.sub('https://github.com/', '')}](#{upstream})"
versions.each do |name, (old, new)|
  server, test, preset = roles[name]
  text = File.read(File.join(after, "docs/releases/#{name}-#{new}.md"))
  # a chart that moves for the library alone, whose default server image it replaces with its own
  unused = name != 'mcp-common' && default && !server && !test && !preset
  subject = if name == 'mcp-common' then "the default #{kinds.call('`helm test`')} image"
            elsif server && name == 'mcp-server' then 'its default image'
            elsif server then "the #{link} server image"
            elsif test then 'the image of its `helm test` pod'
            else "the image of its `#{moved.keys.find { |n| owners.include?(n) }.chomp('-mcp')}` preset"
            end
  lead = "`#{name}` #{new} updates #{subject} from `#{from}` to `#{new_tag}`."
  lead += ' Its server image is the same as before.' if test && !server
  if unused
    lead = "`#{name}` #{new} is built on `mcp-common` #{library[1]}, which updates the default server image from " \
           "`#{from}` to `#{new_tag}`. This chart does not use that image."
  end
  check text.lines.first == "#{lead}\n", "#{name} notes: lead #{text.lines.first.inspect}"
  wanted = ['## What changed', 'Nothing else in the chart changed',
            "## Upgrading from #{old}\n", "#{home}/blob/#{name}-#{new}/README.md#verify-a-chart-release",
            "[Chart README](#{home}/blob/#{name}-#{new}/charts/#{name}/README.md)\n"]
  wanted << "pinned by digest" unless unused
  if rebuilt
    wanted << "`#{new_tag}` is a rebuild of version #{version_of.call(new_tag)}: the version is the same as in " \
              "`#{old_tag}`."
  elsif link
    wanted << "For what changed upstream, see #{link}."
  end
  check !text.include?('For what changed upstream'), "#{name} notes: an upstream line" if rebuilt || !link
  wanted << "The chart is built on `mcp-common` #{library[1]}; it was #{library[0]}." if library && name != 'mcp-common'
  if name == 'mcp-common'
    wanted << 'is a library: you cannot install it'
    check !text.include?('helm upgrade'), "#{name} notes: a library has no upgrade command"
  else
    wanted << "helm upgrade my-release mcp-helm-charts/#{name} --version #{new} --reset-then-reuse-values\n"
  end
  keys = (server ? %w[image.tag image.digest] : []) + (test ? %w[helmTest.image.tag helmTest.image.digest] : [])
  if keys.empty?
    check !text.include?('--reset-values'), "#{name} notes: --reset-values for a note that names no key"
  else
    listed = keys.map { |key| "`#{key}`" }
    wanted << "\nIf you set #{listed[0..-2].join(', ')} or #{listed.last} yourself, that command applies your " \
              "value again, so you do not get the new image.\n"
    # a user with an image of their own keeps its tag and digest: only the others go
    repositories = [('`image.repository`' if server), ('`helmTest.image.repository`' if test)].compact.join(' or ')
    wanted << "\nWhere your #{repositories} names another image than the chart's default, keep the tag and digest " \
              "beside it: they belong to that image.\n" \
              'Remove any other of these keys from your values file, and use `--reset-values -f my-values.yaml` in ' \
              "place of `--reset-then-reuse-values`.\n"
    wanted << 'the file must hold all the others you want to keep'
  end
  wanted.each { |part| check text.include?(part), "#{name} notes: no #{part.inspect}" }
  check text.include?('`image.tag`') == server, "#{name} notes: image.tag"
  check text.include?('`helmTest.image.tag`') == test, "#{name} notes: helmTest.image.tag"
  check text.include?('`image.repository`') == server, "#{name} notes: image.repository"
  check text.include?('`helmTest.image.repository`') == test, "#{name} notes: helmTest.image.repository"
  url = %r{-f https://raw\.githubusercontent\.com/\S+/mcp-server-#{Regexp.escape(new)}/charts/mcp-server/presets/\w+\.yaml}
  check !(text =~ url).nil? == preset, "#{name} notes: preset command"
end

# the reader's list: every line outside release notes, locks, changelogs and scripts that has the old
# image number (the old tag after a rebuild, which keeps the number), and the lines of the READMEs that still
# name the old version of a chart that moved
number = rebuilt ? old_tag.delete_prefix('v') : old_tag[/\d+\.\d+\.\d+/]
image = []
Dir.chdir(after) do
  `git ls-files`.split("\n").sort.each do |path|
    next if path.start_with?('docs/releases/', 'scripts/') || path.end_with?('Chart.lock') || File.symlink?(path)

    changelog = false
    File.read(path, encoding: 'UTF-8').scrub.each_line.with_index(1) do |line, at|
      changelog = line =~ /artifacthub\.io\/changes:/ || (changelog && line =~ /\A {4}/)
      next if changelog && path.end_with?('Chart.yaml')

      bare = path.end_with?('.yaml') && line =~ /\A\s*#.*#{new_digest}/ && !line.include?("@#{new_digest}")
      image << "#{path}:#{at}: #{line.strip}" if bare || line =~ /(?<![\d.])#{Regexp.escape(number)}(?!\.?\d)/
    end
  end
end
got = File.read(list, encoding: 'UTF-8').split("\n")
# and each comment line whose tag moved with the digest of its block
image |= retagged
check((image - got).empty?, "reader's list: missing #{image - got}")
entry = ->(line) { line.match(/\A([^:]+):(\d+): (.*)\z/).captures }
check got == got.uniq.sort_by { |line| [entry.call(line)[0], entry.call(line)[1].to_i] }, "reader's list: order"

olds = versions.values.map(&:first)
readmes = ['README.md'] + versions.keys.map { |name| "charts/#{name}/README.md" }
(got - image).each do |line|
  path, _, text = entry.call(line)
  names = olds.any? { |old| text =~ /(?<![\d.])#{Regexp.escape(old)}(?!\.?\d)/ }
  quiet = text =~ /\A(?:moves:|stays:|stays unlisted|\||version=[\d.]+\z|### From)/
  check readmes.include?(path) && names && !quiet, "reader's list: #{line} should not be on it"
end
readmes.each do |path|
  File.read(File.join(after, path), encoding: 'UTF-8').each_line.with_index(1) do |line, at|
    named = olds.any? { |old| line.include?(old) }
    must = (line.start_with?('stays listed') && named) ||
           (path == 'charts/mcp-common/README.md' && library && line.strip == "version: #{library[0]}")
    check got.include?("#{path}:#{at}: #{line.strip}"), "reader's list: no #{path}:#{at}: #{line.strip}" if must
  end
end

puts @failed
exit @failed.empty? ? 0 : 1
RUBY

# update NAME REPOSITORY OLDTAG OLDDIGEST LEVEL MOVED [PREPARE [NEWTAG]]: run the script on a copy of the
# tree and check every file it changed. PREPARE is applied and committed first.
update() {
  local case_name="$1" repository="$2" old="$3" digest="$4" level="$5" moved="$6" prepare="${7:-}" dir tag out got=0
  dir="$tmp/$case_name"
  : >"$tmp/updated/$case_name"
  cp -R "$base" "$dir"
  if [[ -n $prepare ]] && ! (cd "$dir" && eval "$prepare" && commit) >/dev/null; then
    fail "$case_name: the change '$prepare' failed"
    return
  fi
  cp -R "$dir" "$dir.before"
  tag="${8:-$(bump "$old" "$level")}"
  (cd "$dir" && TMPDIR="$tmp/scratch" "$BASH" "$script" "$repository" "$tag" "$new" >"$dir.list" 2>"$dir.err") || got=$?
  if [[ $got != 0 ]]; then
    fail "$case_name: exit $got: $(cat "$dir.err")"
    return
  fi
  if ! out="$(ruby -Eutf-8:utf-8 "$tmp/verify.rb" "$dir.before" "$dir" "$dir.list" \
    "$repository" "$old" "$digest" "$tag" "$new" "$moved" 2>&1)"; then
    fail "$case_name: $out"
  fi
}

# moved LEVEL CHART...: CHART=patch for each, and for the ones given as CHART:, CHART=LEVEL
moved() {
  local level="$1" name list=''
  shift
  for name in "$@"; do
    if [[ $name == *: ]]; then list+="${name%:}=$level,"; else list+="$name=patch,"; fi
  done
  echo "${list%,}"
}

# the charts an update of each image moves
preset_moves=("$preset_chart:")
if [[ -e $base/$server/presets/${preset_chart%-mcp}.yaml ]]; then preset_moves+=(mcp-server); fi
plain_moves=("$plain_chart:")
if [[ -e $base/$server/presets/${plain_chart%-mcp}.yaml ]]; then plain_moves+=(mcp-server); fi
gateway_moves=(mcp-common: mcp-server:)
for dir in "$base"/charts/*-mcp; do gateway_moves+=("${dir##*/}"); done

# the security flag goes, and a version keeps its quotes and comment
flag="ruby -e 'ARGV.each { |path| text = File.read(path)
  text = text.sub(/^version: (.*)\$/) { \"version: \\\"#{\$1}\\\" # kept\" }
  text = text.sub(/^annotations:\\n/) { \$& + %(  artifacthub.io/containsSecurityUpdates: \"true\"\\n) }
  File.write(path, text) }' $perses_chart/Chart.yaml $server/Chart.yaml"

for level in patch minor; do
  throttle
  update "preset-$level" "$perses" "$perses_tag" "$perses_digest" "$level" "$(moved "$level" "${preset_moves[@]}")" &
  throttle
  update "plain-$level" "$atlas" "$atlas_tag" "$atlas_digest" "$level" "$(moved "$level" "${plain_moves[@]}")" &
  throttle
  update "gateway-$level" "$gateway" "$gateway_tag" "$gateway_digest" "$level" \
    "$(moved "$level" "${gateway_moves[@]}")" &
done
throttle
update security "$perses" "$perses_tag" "$perses_digest" patch "$(moved patch "${preset_moves[@]}")" "$flag" &
# a dated pin: to a later date, and to a higher version built on an earlier one
for level in patch minor; do
  date=2027-01-31
  [[ $level == patch ]] || date=2026-01-01
  throttle
  update "dated-$level" "$atlas" "$on_date" "$atlas_digest" "$level" "$(moved "$level" "${plain_moves[@]}")" \
    "rebuilt $on_date" "$(bump "$atlas_version" "$level")-$date" &
done

# supergateway as a rebuilt pin: a higher N of the pinned version, r10 after r9, and a higher version with a
# lower N. mcp-server keeps the version alone in appVersion.
rebuild_mentions="retag_gateway $r9
  printf 'The server is %s.\\nIts tag is %s.\\n' $gateway_version $r9 >>$server/README.md"
throttle
update rebuild "$gateway" "$r9" "$gateway_digest" patch "$(moved patch "${gateway_moves[@]}")" \
  "$rebuild_mentions" "$gateway_version-r10" &
throttle
update rebuild-new "$gateway" "$r9" "$gateway_digest" minor "$(moved minor "${gateway_moves[@]}")" \
  "retag_gateway $r9" "$(bump "$gateway_version" minor)-r1" &

# the helm test image moves the library's default and every chart, but no chart's server image
test_moves=(mcp-common: mcp-server "${gateway_moves[@]:2}")
throttle
update test-rebuild "$test_repo" "$test_tag" "$test_digest" patch "$(moved patch "${test_moves[@]}")" \
  '' "$test_version-r$((${test_tag##*-r} + 1))" &
for level in patch minor; do
  throttle
  update "test-$level" "$test_repo" "$test_tag" "$test_digest" "$level" "$(moved "$level" "${test_moves[@]}")" &
done
# one image for mcp-server and the helm test pod
throttle
update shared-gateway "$gateway" "$gateway_tag" "$gateway_digest" minor "$(moved minor "${gateway_moves[@]}")" share &
# a product chart whose server image is rebuilt keeps its appVersion
throttle
update plain-rebuild "$atlas" "$atlas_tag" "$atlas_digest" patch "$(moved patch "${plain_moves[@]}")" \
  '' "$atlas_version-r$((${atlas_tag##*-r} + 1))" &
throttle
update plain-rebuild-new "$atlas" "$atlas_tag" "$atlas_digest" minor "$(moved minor "${plain_moves[@]}")" \
  '' "$(bump "$atlas_version" minor)-r1" &
wait

# appVersion stays through a rebuild, and only the old tag is listed, not the version alone
case_name=rebuild
got="$(value "$tmp/rebuild/$server/Chart.yaml" appVersion)" || got=''
[[ $got == "$gateway_version" ]] || fail "$case_name: appVersion '$got', not '$gateway_version'"
grep -qx "$server/README.md:[0-9]*: Its tag is $r9." "$tmp/rebuild.list" || fail "$case_name: the old tag is not listed"
if grep -q "The server is $gateway_version\\.\$" "$tmp/rebuild.list"; then
  fail "$case_name: the version alone is listed"
fi

# appVersion is the whole new tag, and the lines that name the version without its date are listed
for level in patch minor; do
  case_name="dated-$level"
  date=2027-01-31
  [[ $level == patch ]] || date=2026-01-01
  want="$(bump "$atlas_version" "$level")-$date"
  got="$(value "$tmp/dated-$level/$atlas_chart/Chart.yaml" appVersion)" || got=''
  [[ $got == "$want" ]] || fail "$case_name: appVersion '$got', not '$want'"
  for line in "values.yaml:[0-9]*: # $atlas_version itself is rebuilt daily" \
    "README.md:[0-9]*: The server is $atlas_version."; do
    grep -qx "$atlas_chart/$line" "$tmp/dated-$level.list" || fail "$case_name: not listed: $line"
  done
done

case_name=plain-rebuild
got="$(value "$tmp/plain-rebuild/$atlas_chart/Chart.yaml" appVersion)" || got=''
[[ $got == "$atlas_version" ]] || fail "$case_name: appVersion '$got', not '$atlas_version'"

# the whole text of one note, and a change outside charts/, docs/releases/ and README.md is no obstacle
case_name=note
new_tag="$(bump "$perses_tag" patch)"
old_version="$(version "$preset_chart")"
new_version="$(bump "$old_version" patch)"
upstream="$(value "$base/$perses_chart/Chart.yaml" home)"
cat >"$tmp/note.md" <<NOTE
\`$preset_chart\` $new_version updates the [${upstream#https://github.com/}]($upstream) server image from \`$perses:$perses_tag\` to \`$new_tag\`.

## What changed

- The server image is now \`$perses:$new_tag\`, pinned by digest.

Nothing else in the chart changed: no value was added, renamed or removed, and no template changed.
For what changed upstream, see [${upstream#https://github.com/}]($upstream).

## Upgrading from $old_version

Replace \`my-release\` with the name of your installed release.

\`\`\`bash
helm repo update
helm upgrade my-release mcp-helm-charts/$preset_chart --version $new_version --reset-then-reuse-values
\`\`\`

The command needs Helm 3.14 or newer.
If you set \`image.tag\` or \`image.digest\` yourself, that command applies your value again, so you do not get the new image.
Where your \`image.repository\` names another image than the chart's default, keep the tag and digest beside it: they belong to that image.
Remove any other of these keys from your values file, and use \`--reset-values -f my-values.yaml\` in place of \`--reset-then-reuse-values\`.
\`--reset-values\` drops every setting you do not pass again, so the file must hold all the others you want to keep;
\`helm get values my-release -o yaml\` shows the ones your release has now.

To verify the chart signature, follow the
[verification guide]($url/blob/$preset_chart-$new_version/README.md#verify-a-chart-release)
and add \`--verify --keyring ./helm-public.gpg\` to the command.

[Chart README]($url/blob/$preset_chart-$new_version/charts/$preset_chart/README.md)
NOTE
if ! out="$(diff "$tmp/note.md" "$tmp/preset-patch/docs/releases/$preset_chart-$new_version.md" 2>&1)"; then
  fail "release note: $out"
fi
cp -R "$base" "$tmp/outside"
echo x >>"$tmp/outside/mentions.md"
if ! out="$(TMPDIR="$tmp/scratch" "$BASH" "$script" "${preset_args[@]}" "$tmp/outside" 2>&1)"; then
  fail "a change outside the updated areas: $out"
fi
# a comment in a Chart.yaml below a changelog that the new one shortens is listed at its new line
case_name=shifted
cp -R "$base" "$tmp/shifted"
(cd "$tmp/shifted" &&
  edit "$atlas_chart/Chart.yaml" $'artifacthub.io/changes: |\n' \
    $'artifacthub.io/changes: |\n    - kind: fixed\n      description: One.\n    - kind: fixed\n      description: Two.\n' &&
  printf '# The image is %s:%s,\n# digest %s.\n' "$atlas" "$atlas_tag" "$atlas_digest" >>"$atlas_chart/Chart.yaml" &&
  commit)
if ! TMPDIR="$tmp/scratch" "$BASH" "$script" "${plain_args[@]}" "$tmp/shifted" >"$tmp/shifted.list" 2>"$tmp/shifted.err"; then
  fail "shifted comment: $(cat "$tmp/shifted.err")"
fi
for line in "# The image is $atlas:${plain_args[1]}," "# digest $new."; do
  at="$(grep -nxF -- "$line" "$tmp/shifted/$atlas_chart/Chart.yaml" | cut -d: -f1)" || at=''
  if [[ -z $at ]] || ! grep -qxF -- "$atlas_chart/Chart.yaml:$at: $line" "$tmp/shifted.list"; then
    fail "shifted comment: '$line' is not on line '$at' of the list: $(cat "$tmp/shifted.list")"
  fi
done
if [[ -n $(ls -A "$tmp/scratch") ]]; then fail "temporary copies left: $(ls -A "$tmp/scratch")"; fi

if [[ -n $(ls -A "$tmp/failed") ]]; then
  cat "$tmp"/failed/*
  echo "test-update-chart-image: $(cat "$tmp"/failed/* | grep -c '^FAIL') failed"
  exit 1
fi
updates=("$tmp"/updated/*)
echo "test-update-chart-image: all passed ($rows refusals, ${#updates[@]} updates)"
