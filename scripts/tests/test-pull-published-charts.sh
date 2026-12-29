#!/usr/bin/env bash
# Tests for scripts/pull-published-charts.sh, with a stub helm that serves a repository from files
# and hands `package` to the real one. No network.
# PULLER=/path runs them against another copy, with compare-chart-archives.sh next to it.
# shellcheck disable=SC2016 # each condition is eval'd by check
# shellcheck disable=SC2034 # some variables are read only by eval'd conditions
set -euo pipefail

puller="${PULLER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/pull-published-charts.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/pull-published-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0
url=https://charts.example.com/repo

# the fixture is its own repository, whatever the caller's git settings are
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

# stands for the helm settings of whoever runs the script
export HELM_REPOSITORY_CONFIG="$tmp/user/repositories.yaml" HELM_REPOSITORY_CACHE="$tmp/user/cache"
export HELM_CONTENT_CACHE="$tmp/user/content"
mkdir "$tmp/user"
# the script's temporary folders go here, so that one left behind shows
export TMPDIR="$tmp/scratch"
mkdir "$TMPDIR"
echo 'the user repositories' >"$HELM_REPOSITORY_CONFIG"

# the scripts use the standard library only, and loading rubygems is most of the suite's time
export RUBYOPT=--disable-gems

export STATE="$tmp/state"
REAL_HELM="$(command -v helm)" || {
  echo 'test-pull-published-charts: helm not found' >&2
  exit 1
}
export REAL_HELM

# The stub logs each call. $STATE/index lists "<name> <version>", oldest first, and $STATE/late what
# the index gains at read number $LATE_AT. The first $UNREADABLE reads fail. A read caches the index
# as helm does, with the SHA-256 of each archive, unless $STATE/digests holds "<name> <version>
# <digest>" for it; the digest "none" leaves it out. A pull makes $STATE/redeployed, if there, the
# digests of the reads after it. The stub sleep runs $STATE/meanwhile, which stands for what happens
# elsewhere during a wait.
mkdir "$tmp/bin" "$tmp/sleep"
cat >"$tmp/bin/helm" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
[[ $1 != package ]] || exec "$REAL_HELM" "$@"
echo "helm $*" >>"$STATE/calls"
reads=0
[[ ! -f $STATE/reads ]] || reads="$(<"$STATE/reads")"
case "$1" in
  repo) # add published URL --force-update
    echo "$4 $HELM_REPOSITORY_CACHE" >>"$HELM_REPOSITORY_CONFIG"
    echo "$HELM_REPOSITORY_CONFIG $HELM_REPOSITORY_CACHE ${HELM_CONTENT_CACHE-}" >>"$STATE/settings"
    echo "$((reads + 1))" >"$STATE/reads"
    if ((reads < ${UNREADABLE:-0})); then
      echo "Error: looks like \"$4\" is not a valid chart repository" >&2
      exit 1
    fi
    mkdir -p "$HELM_REPOSITORY_CACHE"
    {
      printf '%s\n' 'apiVersion: v1' 'entries:'
      last=''
      while read -r name version; do
        [[ $name == "$last" ]] || echo "  $name:"
        last="$name"
        digest="$(awk -v name="$name" -v version="$version" '$1 == name && $2 == version { print $3 }' "$STATE/digests")"
        file="$STATE/published/$name-$version.tgz"
        [[ -n $digest || ! -f $file ]] || digest="$(shasum -a 256 "$file" | cut -d ' ' -f 1)"
        # an index keeps the digest of an archive that is no longer served
        [[ -n $digest ]] || digest="$(printf 'f%.0s' {1..64})"
        # helm writes times unquoted, which YAML reads as times
        printf '%s\n' "  - version: $version" '    created: 2026-01-01T00:00:00.000000001Z' '    description: Modèle'
        [[ $digest == none ]] || echo "    digest: \"$digest\""
      done < <({
        cat "$STATE/index"
        if ((reads + 1 >= ${LATE_AT:-1000})); then cat "$STATE/late"; fi
      } | sort -s -k 1,1)
      echo 'generated: 2026-01-01T00:00:00.000000001Z'
    } >"$HELM_REPOSITORY_CACHE/published-index.yaml"
    echo '"published" has been added to your repositories'
    ;;
  search) # repo published/ [--versions] [--devel] -o json
    versions=false devel=false
    [[ " $* " != *' --versions '* ]] || versions=true
    [[ " $* " != *' --devel '* ]] || devel=true
    {
      cat "$STATE/index"
      if ((reads >= ${LATE_AT:-1000})); then cat "$STATE/late"; fi
    } | jq -Rn --argjson versions "$versions" --argjson devel "$devel" '
      [inputs | split(" ") | {name: ("published/" + .[0]), version: .[1]}]
      | if $devel then . else map(select(.version | contains("-") | not)) end
      | if $versions then . else group_by(.name) | map(last) end'
    ;;
  pull) # published/NAME --version VERSION --destination DIR
    cp "$STATE/published/${2#published/}-$4.tgz" "$6/"
    [[ ! -f $STATE/redeployed ]] || cp "$STATE/redeployed" "$STATE/digests"
    ;;
esac
SH
cat >"$tmp/sleep/sleep" <<'SH'
#!/usr/bin/env bash
echo "sleep $*" >>"$STATE/calls"
[[ ! -f $STATE/meanwhile ]] || bash "$STATE/meanwhile"
SH
chmod +x "$tmp/bin/helm" "$tmp/sleep/sleep"

# publish NAME: put what the tree packages as that chart into the repository's files
publish() {
  HELM_REPOSITORY_CONFIG="$tmp/no-repositories.yaml" \
    "$REAL_HELM" package "charts/$1" --dependency-update --destination "$STATE/published" >/dev/null
  rm -rf "charts/$1/charts"
}
set_version() { # set_version NAME VERSION
  sed "s/^version: .*/version: $2/" "charts/$1/Chart.yaml" >chart.tmp
  mv chart.tmp "charts/$1/Chart.yaml"
}
commit() { # commit MESSAGE: commit everything and move main at origin to it
  git add charts
  git commit -q -m "$1"
  git push -q origin HEAD:refs/heads/main
}
release() { # release NAME VERSION: bump on main, tag and publish
  set_version "$1" "$2"
  commit "$1 $2"
  git tag "$1-$2"
  git push -q origin "refs/tags/$1-$2"
  publish "$1"
}
untag() { # untag TAG...: as if these had never been released
  git tag -d "$@" >/dev/null
  git -C "$tmp/remote" tag -d "$@" >/dev/null
}
index() { printf '%s\n' "$@" >"$STATE/index"; }
late() { printf '%s\n' "$@" >"$STATE/late"; }

# A library and a chart built on it, both released at 0.1.0, then a change on main with no bump: the
# tree no longer packages as what was released. Built once and copied for each case.
mkdir -p "$STATE/published" "$tmp/base/charts/common/templates" "$tmp/base/charts/demo/templates"
cd "$tmp/base"
git init -q -b main
git init -q --bare -b main "$tmp/remote"
git remote add origin "$tmp/remote"
printf '%s\n' 'apiVersion: v2' 'name: common' 'type: library' 'version: 0.1.0' >charts/common/Chart.yaml
printf '%s\n' '{{- define "common.cm" -}}' 'apiVersion: v1' 'kind: ConfigMap' 'metadata: {name: x}' '{{- end }}' \
  >charts/common/templates/_cm.tpl
printf '%s\n' 'apiVersion: v2' 'name: demo' 'version: 0.1.0' 'dependencies:' \
  '  - {name: common, version: 0.1.0, repository: "file://../common"}' >charts/demo/Chart.yaml
echo 'key: value' >charts/demo/values.yaml
echo '{{ include "common.cm" . }}' >charts/demo/templates/cm.yaml
HELM_REPOSITORY_CONFIG="$tmp/no-repositories.yaml" "$REAL_HELM" dependency update --skip-refresh charts/demo >/dev/null
rm -r charts/demo/charts
commit released
git tag common-0.1.0
git tag demo-0.1.0
git push -q origin --tags
publish common
publish demo
echo 'key: moved on' >charts/demo/values.yaml
commit 'moved on'
mv "$STATE/published" "$tmp/base-published"
mv "$tmp/remote" "$tmp/base-remote"

fixture() {
  cd "$tmp"
  rm -rf work remote releaser released.tgz "$STATE"
  mkdir "$STATE"
  cp -R base work
  cp -R base-remote remote
  cp -R base-published "$STATE/published"
  cd work
  index 'common 0.1.0' 'demo 0.1.0'
  : >"$STATE/calls"
  : >"$STATE/late"
  : >"$STATE/digests"
  echo 'the user repositories' >"$HELM_REPOSITORY_CONFIG"
  export WAIT_SECONDS=0 POLL_SECONDS=0 UNREADABLE=0 LATE_AT=1000
}

# run [ARG...]: run the script, keeping its status, output and calls
run() {
  (($#)) || set -- "$url" out
  : >"$STATE/calls"
  rm -f "$STATE/reads"
  status=0
  output="$(PATH="${run_path-$tmp/bin:$PATH}" "$BASH" "$puller" "$@" 2>&1)" || status=$?
  calls="$(<"$STATE/calls")"
  reads=0
  [[ ! -f $STATE/reads ]] || reads="$(<"$STATE/reads")"
}
check() { # LABEL CONDITION
  if ! eval "$2"; then
    echo "FAIL $1: $2"
    printf '  status %s\n  output: %s\n  calls: %s\n' "$status" "$output" "$calls"
    failures=$((failures + 1))
  fi
}
archives() { # the names of the archives in out/
  find out -name '*.tgz' 2>/dev/null | sed 's|.*/||' | sort | paste -s -d , -
}
passed() { # passed NAME VERSION: the line for a chart that passed
  [[ $'\n'"$output"$'\n' == *$'\n'"pull-published-charts: $1 $2 equals its release tag"$'\n'* ]]
}
no_leftovers() { # no temporary folder of the script is left
  [[ -z $(find "$TMPDIR" -maxdepth 1 -name 'pull-published-charts.*') ]]
}
# refuses LABEL STATUS MESSAGE: stops with MESSAGE before it pulls or keeps anything
refuses() {
  check "$1" "[[ \$status == $2 && \$output == *'$3'* ]]"
  check "$1: nothing pulled" '[[ $calls != *"helm pull"* && -z $(archives) ]]'
}

both=common-0.1.0.tgz,demo-0.1.0.tgz

# ── Equal ────────────────────────────────────────────────────────────────────
fixture
run
check 'all equal' '[[ $status == 0 && $(archives) == "$both" && $reads == 1 ]]'
check 'all equal: a line for each chart, the library too' 'passed common 0.1.0 && passed demo 0.1.0'
check 'all equal: the served archives' 'cmp -s out/demo-0.1.0.tgz "$STATE/published/demo-0.1.0.tgz"'
check 'all equal: pulled from the repository' \
  '[[ $calls == *"helm repo add published $url --force-update"*"helm pull published/demo --version 0.1.0 "* ]]'
check 'the script is executable, as the workflow runs it' '[[ -x $puller ]]'
check 'all equal: fetched from origin' '[[ -s .git/FETCH_HEAD ]]'
check 'all equal: no wait' '[[ $output != *"waiting up to"* ]]'
check 'all equal: no temporary folder left' no_leftovers

# ── The user's helm settings ─────────────────────────────────────────────────
check 'repository config untouched' '[[ $(<"$HELM_REPOSITORY_CONFIG") == "the user repositories" ]]'
check 'repository cache untouched' '[[ ! -e $HELM_REPOSITORY_CACHE ]]'
read -r config repository content <"$STATE/settings"
check 'settings of its own' \
  '[[ $config == "$TMPDIR"/pull-published-charts.*/repositories.yaml && $repository == "${config%/*}/repository" ]]'
check 'content cache of its own' '[[ $content == "${config%/*}/content" ]]'

# ── Waiting for the index ────────────────────────────────────────────────────
fixture
release demo 0.2.0
late 'demo 0.2.0'
export LATE_AT=2 WAIT_SECONDS=30
run "$url" out 'demo=0.2.0'
check 'expected on the second read' '[[ $status == 0 && $reads == 2 && $(archives) == common-0.1.0.tgz,demo-0.2.0.tgz ]]'
check 'expected on the second read: line' 'passed demo 0.2.0'

fixture
release demo 0.2.0
run "$url" out 'demo=0.2.0'
refuses 'expected never listed' 1 'does not list demo 0.2.0'
export WAIT_SECONDS=3 # whole seconds pass, so room for a slow first read
run "$url" out 'demo=0.2.0'
refuses 'expected never listed within the limit' 1 'does not list demo 0.2.0'
check 'read until the limit' '((reads > 1))'

# EXPECTED alone makes it required: no tag says so here
fixture
run "$url" out 'demo=0.3.0'
refuses 'expected with no tag' 1 'does not list demo 0.3.0'

fixture
run "$url" out 'demo=0.2.0 common=0.3.0'
refuses 'two missing' 1 'does not list demo 0.2.0'
check 'two missing: both named' '[[ $output == *"does not list common 0.3.0"* ]]'

fixture
index 'common 0.1.0' 'demo 0.0.9'
run
refuses 'a released version the index lacks' 1 'does not list demo 0.1.0'

# ── Versions not yet released ────────────────────────────────────────────────
fixture
set_version demo 0.2.0
commit 'demo waits for its release'
run
check 'untagged tree version' '[[ $status == 0 && $(archives) == "$both" ]] && passed demo 0.1.0'

fixture
index 'common 0.1.0'
untag demo-0.1.0
run
check 'chart never released' '[[ $status == 0 && $(archives) == common-0.1.0.tgz ]]'
check 'chart never released: notice' '[[ $output == *"::notice::$url lists no stable version of demo: not checked"* ]]'

# ── Which release tags are required ──────────────────────────────────────────
# an unreleased bump on main hides nothing
fixture
set_version demo 0.2.0
commit 'demo waits for its release'
index 'common 0.1.0'
run
refuses 'a bump on main, and the chart gone from the index' 1 'does not list demo 0.1.0'

fixture
release demo 0.2.0
set_version demo 0.3.0
commit 'demo waits for its release'
run
refuses 'a bump on main, and the index gone back' 1 'does not list demo 0.2.0'

fixture
git tag demo-0.9.0
git tag demo-0.10.0
index 'common 0.1.0' 'demo 0.1.0' 'demo 0.9.0'
run
refuses '0.10.0 is newer than 0.9.0' 1 'does not list demo 0.10.0'

fixture
git tag demo-0.9.0
release demo 0.10.0
index 'common 0.1.0' 'demo 0.10.0'
run
check 'only the newest is required' '[[ $status == 0 && $(archives) == common-0.1.0.tgz,demo-0.10.0.tgz ]]'

# demo is the start of demo-server
fixture
cp -R charts/demo charts/demo-server
sed 's/^name: demo$/name: demo-server/' charts/demo/Chart.yaml >charts/demo-server/Chart.yaml
release demo-server 9.0.0
index 'common 0.1.0' 'demo 0.1.0' 'demo-server 9.0.0'
run
check 'the tag of a longer name' \
  '[[ $status == 0 && $(archives) == common-0.1.0.tgz,demo-0.1.0.tgz,demo-server-9.0.0.tgz ]]'
index 'common 0.1.0' 'demo-server 9.0.0'
rm -r out
run
refuses 'the tag of a longer name hides nothing' 1 'does not list demo 0.1.0'

# nor is it a release of a chart that has none of its own
fixture
cp -R charts/demo charts/demo-bar
sed 's/^name: demo$/name: demo-bar/' charts/demo/Chart.yaml >charts/demo-bar/Chart.yaml
release demo-bar 2.0.0
untag demo-0.1.0
index 'common 0.1.0' 'demo-bar 2.0.0'
run
check 'the tag of a longer name is no release' \
  '[[ $status == 0 && $(archives) == common-0.1.0.tgz,demo-bar-2.0.0.tgz ]]'
check 'the tag of a longer name is no release: notice' '[[ $output == *"lists no stable version of demo: not checked"* ]]'

fixture
git tag demo-0.2.0-rc.1
run
check 'a prerelease tag is not required' '[[ $status == 0 && $(archives) == "$both" ]]'

fixture
git checkout -q -b side
git commit -q --allow-empty -m side
git tag demo-0.2.0
git checkout -q main
run
check 'a tag only on another branch is not required' '[[ $status == 0 && $(archives) == "$both" ]]'

# ── Prereleases ──────────────────────────────────────────────────────────────
fixture
release demo 0.2.0-rc.1
index 'common 0.1.0' 'demo 0.1.0' 'demo 0.2.0-rc.1'
run "$url" out 'demo=0.2.0-rc.1'
check 'prerelease in EXPECTED' '[[ $status == 0 && $(archives) == common-0.1.0.tgz,demo-0.2.0-rc.1.tgz ]]'
rm -r out
run
check 'newest stable without EXPECTED' '[[ $status == 0 && $(archives) == "$both" ]]'

# ── An unreadable repository ─────────────────────────────────────────────────
fixture
export UNREADABLE=1 WAIT_SECONDS=30
run
check 'unreadable, then readable' '[[ $status == 0 && $reads == 2 && $(archives) == "$both" ]]'

fixture
export UNREADABLE=1000000
run
refuses 'unreadable to the end' 1 "cannot read the chart repository $url"
check 'unreadable to the end: no temporary folder left' no_leftovers

fixture
export UNREADABLE=2
unset WAIT_SECONDS POLL_SECONDS
run_path="$tmp/sleep:$tmp/bin:$PATH" run
check 'default pause' '[[ $status == 0 && $reads == 3 && $calls == *$'\''\nsleep 20\n'\''* ]]'
waiting="pull-published-charts: waiting up to 900 s for the index of $url"
check 'default limit, said when it waits' '[[ $output == *"$waiting"* ]]'
check 'said once' '[[ $output != *"$waiting"*"$waiting"* ]]'

fixture
for variable in WAIT_SECONDS POLL_SECONDS; do
  export "$variable=1m"
  run
  refuses "$variable not a number" 1 'must be whole numbers'
  export "$variable=0"
done

# ── Release tags ─────────────────────────────────────────────────────────────
fixture
index 'common 0.1.0' 'demo 0.1.0' 'demo 0.9.0'
cp "$STATE/published/demo-0.1.0.tgz" "$STATE/published/demo-0.9.0.tgz"
run
check 'tag missing' '[[ $status == 1 && $output == *"demo 0.9.0: there is no tag demo-0.9.0"* ]]'
check 'tag missing: the other chart passed' '[[ $(archives) == common-0.1.0.tgz ]] && passed common 0.1.0'
check 'tag missing: no temporary folder left' no_leftovers

# an old clone: neither its tags nor its origin/main has the release
fixture
release demo 0.2.0
git tag -d demo-0.2.0 >/dev/null
git update-ref refs/remotes/origin/main HEAD~1
index 'common 0.1.0' 'demo 0.1.0' 'demo 0.2.0'
run
check 'tag that only origin has' '[[ $status == 0 && $(archives) == common-0.1.0.tgz,demo-0.2.0.tgz ]]'
check 'tag that only origin has: line' 'passed demo 0.2.0'

# the archive matches its tag, so only the branch check can refuse it
fixture
git checkout -q -b side
set_version demo 0.2.0
git commit -q -a -m side
git tag demo-0.2.0
publish demo
git checkout -q -
index 'common 0.1.0' 'demo 0.1.0' 'demo 0.2.0'
run
check 'tag not on origin/main' '[[ $status == 1 && $output == *"the tag demo-0.2.0 is not on origin/main"* ]]'
check 'tag not on origin/main: not kept' '[[ $(archives) == common-0.1.0.tgz ]]'

# ── An old or partial clone ──────────────────────────────────────────────────
# what actions/checkout leaves in a re-run after main has moved on: every tag, and origin/main put
# back to the run's own commit
fixture
old="$(git rev-parse HEAD)"
release demo 0.2.0
git update-ref refs/remotes/origin/main "$old"
index 'common 0.1.0' 'demo 0.1.0' 'demo 0.2.0'
run
check 'origin/main behind origin' '[[ $status == 0 && $(archives) == common-0.1.0.tgz,demo-0.2.0.tgz ]]'
git update-ref refs/remotes/origin/main "$old"
index 'common 0.1.0' 'demo 0.1.0'
rm -r out
run
refuses 'origin/main behind origin, and the version gone' 1 'does not list demo 0.2.0'

# the release is made in another clone, and reaches origin only while the script waits
fixture
cp -R . "$tmp/releaser"
cd "$tmp/releaser"
set_version demo 0.2.0
git commit -q -a -m 'demo 0.2.0'
git tag demo-0.2.0
publish demo
cd "$tmp/work"
echo "git -C '$tmp/releaser' push -q origin HEAD:refs/heads/main refs/tags/demo-0.2.0" >"$STATE/meanwhile"
late 'demo 0.2.0'
export LATE_AT=2 WAIT_SECONDS=30
run_path="$tmp/sleep:$tmp/bin:$PATH" run "$url" out 'demo=0.2.0'
check 'a release made during the wait' \
  '[[ $status == 0 && $reads == 2 && $(archives) == common-0.1.0.tgz,demo-0.2.0.tgz ]]'

# nor a setting that would fetch it
fixture
git update-ref -d refs/remotes/origin/main
git config --unset remote.origin.fetch
run
check 'no origin/main yet' '[[ $status == 0 && $(archives) == "$both" ]]'

# a clone made with --no-tags
fixture
release demo 0.2.0
git tag -d demo-0.2.0 >/dev/null
git config remote.origin.tagOpt --no-tags
run
refuses 'a release tag that the clone does not follow' 1 'does not list demo 0.2.0'

# ── An origin that cannot be fetched ─────────────────────────────────────────
# origin/main and the tags are there, so only the failed fetch can stop these
unfetched='cannot fetch main and the tags from origin'
fixture
git remote remove origin
git update-ref refs/remotes/origin/main HEAD
run
refuses 'no origin' 1 "$unfetched"
check 'no origin: before the index is read' '[[ -z $calls ]]'

fixture
git remote set-url origin "$tmp/nowhere"
run
refuses 'origin that cannot be read' 1 "$unfetched"
check 'origin that cannot be read: before the index is read' '[[ -z $calls ]]'
check 'origin that cannot be read: no tag blamed' '[[ $output != *"differs from origin"* ]]'

# git cannot write origin/main, and every tag is as at origin
fixture
git update-ref refs/remotes/origin/main HEAD~1
touch .git/refs/remotes/origin/main.lock
run
refuses 'origin/main cannot be written' 1 "$unfetched"
check 'origin/main cannot be written: no tag blamed' '[[ $output != *"differs from origin"* ]]'

fixture
index 'common 0.1.0'
late 'demo 0.1.0'
echo "rm -rf '$tmp/remote'" >"$STATE/meanwhile"
export LATE_AT=2 WAIT_SECONDS=30
run_path="$tmp/sleep:$tmp/bin:$PATH" run
refuses 'origin gone during the wait' 1 "$unfetched"

# ── A tag that differs from origin ───────────────────────────────────────────
# the clone has demo-0.1.0 on another commit; an annotated tag that is equal on both sides is not named
fixture
git tag -a -m note note HEAD
git push -q origin refs/tags/note
git tag -f demo-0.1.0 HEAD >/dev/null
here="$(git rev-parse refs/tags/demo-0.1.0)"
there="$(git -C "$tmp/remote" rev-parse refs/tags/demo-0.1.0)"
run
refuses 'a tag that differs' 1 'the tag demo-0.1.0 differs from origin'
check 'a tag that differs: the fetch failed' '[[ $here != "$there" && $output == *"$unfetched"* ]]'
check 'a tag that differs: no other is named' \
  '[[ $output != *"the tag common-0.1.0 differs"* && $output != *"the tag note differs"* ]]'
check 'a tag that differs: not moved here' '[[ $(git rev-parse refs/tags/demo-0.1.0) == "$here" ]]'
check 'a tag that differs: not moved at origin' \
  '[[ $(git -C "$tmp/remote" rev-parse refs/tags/demo-0.1.0) == "$there" ]]'

# origin moves two tags while the script waits
fixture
index 'common 0.1.0'
late 'demo 0.1.0'
echo "git -C '$tmp/remote' tag -f common-0.1.0 main; git -C '$tmp/remote' tag -f demo-0.1.0 main" >"$STATE/meanwhile"
export LATE_AT=2 WAIT_SECONDS=30
run_path="$tmp/sleep:$tmp/bin:$PATH" run
refuses 'tags moved during the wait' 1 'the tag common-0.1.0 differs from origin'
check 'tags moved during the wait: each named' '[[ $output == *"the tag demo-0.1.0 differs from origin"* ]]'

# ── Archives that differ ─────────────────────────────────────────────────────
# the first chart fails and the second is still checked, then the other way round
fixture
echo '# changed' >>charts/common/templates/_cm.tpl
publish common
git checkout -q charts
run
check 'library differs' \
  '[[ $status == 1 && $output == *"common 0.1.0: the published archive is not what tag common-0.1.0 packages"* ]]'
check 'library differs: demo still checked' '[[ $(archives) == demo-0.1.0.tgz ]] && passed demo 0.1.0'
check 'library differs: no pass line' '! passed common 0.1.0'

fixture
publish demo
run
check 'archives differ' \
  '[[ $status == 1 && $output == *"demo 0.1.0: the published archive is not what tag demo-0.1.0 packages"* ]]'
check 'archives differ: not left in the folder' '[[ $(archives) == common-0.1.0.tgz ]]'

fixture
rm "$STATE/published/demo-0.1.0.tgz"
run
check 'pull fails' '[[ $status == 1 && $output == *"demo 0.1.0: cannot pull demo-0.1.0.tgz"* ]]'
check 'pull fails: the other chart passed' '[[ $(archives) == common-0.1.0.tgz ]]'

fixture
git tag demo-0.3.0
index 'common 0.1.0' 'demo 0.1.0' 'demo 0.3.0'
cp "$STATE/published/demo-0.1.0.tgz" "$STATE/published/demo-0.3.0.tgz"
run
check 'tag of another version' \
  '[[ $status == 1 && $output == *"the chart at tag demo-0.3.0 does not package as demo-0.3.0.tgz"* ]]'

# ── The index's digest ───────────────────────────────────────────────────────
sha() { shasum -a 256 "$1" | cut -d ' ' -f 1; }
digest() { echo "demo 0.1.0 $1" >"$STATE/digests"; }

# the same files, compressed again: the contents equal the tag's and only the digest can tell
fixture
served="$STATE/published/demo-0.1.0.tgz"
released="$(sha "$served")"
cp "$served" "$tmp/released.tgz"
gunzip -c "$tmp/released.tgz" | gzip -n -1 >"$served"
digest "$released"
check 'other bytes: not the released file' '[[ $(sha "$served") != "$released" ]]'
check 'other bytes: the same files' '"${puller%/*}/compare-chart-archives.sh" "$tmp/released.tgz" "$served"'
run
check 'other bytes' \
  '[[ $status == 1 && $output == *"demo 0.1.0: demo-0.1.0.tgz has SHA-256 $(sha "$served"), the index of $url lists $released"* ]]'
check 'other bytes: not kept' '[[ $(archives) == common-0.1.0.tgz ]] && ! passed demo 0.1.0'
check 'other bytes: the other chart passed' 'passed common 0.1.0'

no_digest="demo 0.1.0: the index of $url gives no SHA-256 digest of 64 hex digits"
hex="$(printf 'a%.0s' {1..64})"
for listed in none "${hex%?}" "${hex}a" "${hex%?}g" "sha1:$hex" sha256: "sha256:sha256:$hex"; do
  fixture
  digest "$listed"
  run
  check "digest '$listed'" '[[ $status == 1 && $output == *"$no_digest"* ]]'
  check "digest '$listed': not pulled or kept" \
    '[[ $calls != *"helm pull published/demo "* && $(archives) == common-0.1.0.tgz ]]'
  check "digest '$listed': the other chart passed" 'passed common 0.1.0'
done

for form in plain prefixed capitals; do
  fixture
  value="$(sha "$STATE/published/demo-0.1.0.tgz")"
  case $form in
    prefixed) value="sha256:$value" ;;
    capitals) value="$(tr a-f A-F <<<"$value")" ;;
  esac
  digest "$value"
  run
  check "$form digest" '[[ $status == 0 && $(archives) == "$both" ]]'
done

# a new index is deployed after the script's read: the digest still comes from what it read
fixture
echo "demo 0.1.0 $hex" >"$STATE/redeployed"
run
check 'index redeployed after the read' '[[ $status == 0 && $reads == 1 && $(archives) == "$both" ]]'
check 'index redeployed after the read: it was' '[[ $(<"$STATE/digests") == "demo 0.1.0 $hex" ]]'

# ── What the index says ──────────────────────────────────────────────────────
fixture
index 'common 0.1.0' 'demo 0.1.0' 'demo 9/../9'
run
check 'unsafe version' '[[ $status == 1 && $output == *"demo: the version that $url lists is not of"* ]]'
check 'unsafe version: not printed or pulled' '[[ $output != *9/../9* && $calls != *9/../9* ]]'
check 'unsafe version: the other chart passed' '[[ $(archives) == common-0.1.0.tgz ]]'

# ── Nothing published ────────────────────────────────────────────────────────
fixture
: >"$STATE/index"
run
refuses 'an empty index after releases' 1 'does not list demo 0.1.0'
untag common-0.1.0 demo-0.1.0
run
refuses 'nothing published' 1 'no chart was checked'

# ── EXPECTED ─────────────────────────────────────────────────────────────────
fixture
touch a=1
for entry in demo demo= =0.1.0 'demo=0.1.0;x' 'demo=*' '*' 'demo=$(x)' demo=1/2 'demo==1' 'demo=0.1.0 extra'; do
  run "$url" out "$entry"
  refuses "malformed EXPECTED '$entry'" 1 'EXPECTED must be <name>=<version> entries'
  check "malformed EXPECTED '$entry': no calls" '[[ -z $calls ]]'
done
for entry in other=0.1.0 ..=0.1.0 .=0.1.0 'demo=0.1.0 dem=0.1.0'; do
  run "$url" out "$entry"
  refuses "EXPECTED '$entry' names no chart" 1 'which is no chart under charts/'
  check "EXPECTED '$entry': no calls" '[[ -z $calls ]]'
done
run "$url" out 'demo=0.1.0 demo=0.2.0'
refuses 'a chart named twice' 1 'EXPECTED names demo twice'
run "$url" out $'  demo=0.1.0 \n common=0.1.0 '
check 'spaces and newlines' '[[ $status == 0 && $(archives) == "$both" ]]'

# ── The output folder ────────────────────────────────────────────────────────
for stale in stale-1.0.0.tgz .hidden.tgz; do
  fixture
  mkdir out
  echo stale >"out/$stale"
  run
  check "$stale" '[[ $status == 1 && $output == *"out already holds an archive"* && -z $calls ]]'
  check "$stale: untouched" "[[ \$(archives) == $stale && \$(<out/$stale) == stale ]]"
done
fixture
mkdir out
touch out/notes.txt
run
check 'other files in the folder' '[[ $status == 0 && $(archives) == "$both" ]]'
fixture
touch out
run
refuses 'output is a file' 1 'cannot create out'

# ── Arguments and where it runs ──────────────────────────────────────────────
rejects() { # LABEL ARG...
  local label="$1"
  shift
  status=0
  : >"$STATE/calls"
  output="$(PATH="$tmp/bin:$PATH" "$BASH" "$puller" "$@" 2>&1)" || status=$?
  calls="$(<"$STATE/calls")"
  refuses "$label" 2 'usage: pull-published-charts.sh'
}
fixture
rejects 'no arguments'
rejects 'one argument' "$url"
rejects 'four arguments' "$url" out demo=0.1.0 extra
rejects 'empty repository' '' out
rejects 'option as repository' --upgrade-from out
rejects 'empty output folder' "$url" ''

mkdir "$tmp/no-tools"
run_path="$tmp/no-tools" run
refuses 'no tools' 1 'helm not found'
mv charts elsewhere
run
refuses 'not the repository root' 1 'no charts found under charts/'

if ((failures)); then
  echo "test-pull-published-charts: ${failures} failed"
  exit 1
fi
echo "test-pull-published-charts: all passed"
