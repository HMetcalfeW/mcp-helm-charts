#!/usr/bin/env bash
# Tests for scripts/propose-image-update.sh, on a real checkout and a local origin, with a stub gh that
# builds GitHub's tree, commit and branch in that origin, and stubs for the updater and the release lister;
# and for the steps of the Chart image updates workflow that propose and report (needs git, jq and ruby).
# No network. PROPOSER=/path runs them against another copy.
# shellcheck disable=SC2016,SC2034 # the stub bodies are literal; setups and checks are eval'd and read the variables
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
proposer="${PROPOSER:-$root/scripts/propose-image-update.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/test-propose-image-update.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# the developer's git settings, such as commit signing, stay out
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t \
  GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
REAL_GIT="$(command -v git)"
export REAL_GIT

mkdir "$tmp/bin" "$tmp/git-bin"
# FAIL_GIT=branch or main makes that lookup on origin fail, fetch and grep that command, grep with git's
# status for an error; everything else is git. It is on the path of those rows only: a shell for every git
# call is slow.
cat >"$tmp/git-bin/git" <<'STUB'
#!/usr/bin/env bash
case "${FAIL_GIT:-} $*" in
  'branch ls-remote --heads '* | 'main ls-remote origin refs/heads/main' | 'fetch fetch '*) exit 128 ;;
  'grep grep '*) exit 2 ;;
esac
exec "$REAL_GIT" "$@"
STUB
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail

refuse() {
  echo "gh: HTTP 500 ($1)" >&2
  exit 1
}
origin() { "$REAL_GIT" --git-dir="$LOG/../origin.git" "$@"; }

[[ $1 == api ]] || refuse "call $*"
shift
paginate='' method=GET path='' jqf='' input=''
fields=()
while (($#)); do
  case $1 in
    --paginate) paginate=1 ;;
    --method) method=$2; shift ;;
    --jq) jqf=$2; shift ;;
    --input) input=$2; shift ;;
    --silent) ;;
    -f) fields+=("$2"); shift ;;
    repos/o/r/*) path="${1#repos/o/r/}" ;;
    *) refuse "argument $1" ;;
  esac
  shift
done
field() {
  local each
  for each in ${fields[@]+"${fields[@]}"}; do
    [[ $each != "$1="* ]] || printf '%s' "${each#*=}"
  done
}

case "$method $path" in
  'GET issues?state=open&creator=github-actions%5Bbot%5D&per_page=100')
    [[ ${FAIL_GH:-} != list ]] || refuse list
    jq '.[:1]' "$LOG/issues.json"
    [[ -z $paginate ]] || jq '.[1:]' "$LOG/issues.json"
    ;;
  'GET issues/'*'/comments?per_page=100')
    [[ ${FAIL_GH:-} != comments ]] || refuse comments
    number="${path#issues/}"
    file="$LOG/comments.json"
    [[ ${number%%/*} == 7 ]] || file="$LOG/comments-${number%%/*}.json"
    [[ -f $file ]] || echo '[]' >"$file"
    jq '.[:1]' "$file"
    [[ -z $paginate ]] || jq '.[1:]' "$file"
    ;;
  'POST git/trees')
    [[ ${FAIL_GH:-} != tree && $jqf == .sha ]] || refuse tree
    echo tree >>"$LOG/calls"
    export GIT_INDEX_FILE="$LOG/index"
    origin read-tree "$(jq -r .base_tree "$input")"
    for ((i = 0; i < $(jq '.tree | length' "$input"); i++)); do
      blob="$(jq -j ".tree[$i].content" "$input" | origin hash-object -w --stdin)"
      [[ $(jq -r ".tree[$i].type" "$input") == blob ]] || refuse type
      origin update-index --add --cacheinfo "$(jq -r ".tree[$i].mode" "$input"),$blob,$(jq -r ".tree[$i].path" "$input")"
    done
    if [[ -n ${OTHER_TREE:-} ]]; then
      jq -r .base_tree "$input"
    else
      origin write-tree
    fi
    ;;
  'POST git/commits')
    [[ ${FAIL_GH:-} != commit ]] || refuse commit
    echo commit >>"$LOG/calls"
    cp "$input" "$LOG/commit.json"
    sha="$(origin commit-tree "$(jq -r .tree "$input")" -p "$(jq -r '.parents[0]' "$input")" \
      -m "$(jq -r .message "$input")")"
    jq -n --arg sha "$sha" --argjson verified "${VERIFIED:-true}" \
      '{sha: $sha, verification: {verified: $verified, reason: "unsigned"}}'
    ;;
  'POST git/refs')
    [[ ${FAIL_GH:-} != ref ]] || refuse ref
    echo "ref $(field ref)" >>"$LOG/calls"
    origin update-ref "$(field ref)" "$(field sha)" 0000000000000000000000000000000000000000
    ;;
  'DELETE git/refs/heads/'*)
    echo "delete ${path#git/}" >>"$LOG/calls"
    [[ ${FAIL_GH:-} != delete* ]] || refuse delete
    origin update-ref -d "${path#git/}"
    ;;
  'POST issues/'*'/comments')
    number="${path#issues/}"
    echo "comment ${number%/comments}" >>"$LOG/calls"
    [[ ${FAIL_COMMENT:-} != 1 ]] || refuse comment
    field body >"$LOG/comment"
    file="$LOG/comments.json"
    [[ ${number%/comments} == 7 ]] || file="$LOG/comments-${number%/comments}.json"
    [[ -f $file ]] || echo '[]' >"$file"
    jq --arg body "$(field body)" \
      '. + [{id: (length + 1), body: $body, user: {login: "github-actions[bot]"}, created_at: "1", updated_at: "1"}]' \
      "$file" >"$file.new"
    mv "$file.new" "$file"
    ;;
  *) refuse "call $method $path" ;;
esac
STUB
chmod +x "$tmp/git-bin/git" "$tmp/bin/gh"

sha() { printf 'sha256:'; printf "%064d" 0 | tr 0 "$1"; }
old="$(sha a)" new="$(sha b)"
export NEW_DIGEST="$new"

# A checkout with a server chart, the generic chart and the library, a symlink and a script. o/srv is
# alpha-mcp's server and o/gw is supergateway.
mkdir -p "$tmp/fixture/work" "$tmp/fixture/log"
cd "$tmp/fixture/work"
git init -q --template= -b main
mkdir -p charts/alpha-mcp charts/mcp-common charts/mcp-server/ci charts/mcp-server/presets docs/releases scripts
chart() { # NAME VERSION [TYPE] [IMAGE_LINE...]
  local name="$1" version="$2" type="$3"
  shift 3
  printf 'name: %s\nversion: %s\ntype: %s\n' "$name" "$version" "$type" >"charts/$name/Chart.yaml"
  (($# == 0)) || { printf 'annotations:\n  artifacthub.io/images: |\n'; printf '    - {name: %s, image: "%s"}\n' "$@"; } \
    >>"charts/$name/Chart.yaml"
}
chart alpha-mcp 1.2.0 application srv-server "ghcr.io/o/srv:v1.2.0@$old" helm-test "o/gw:4.5.0-uvx@$old"
chart mcp-server 0.8.0 application supergateway "o/gw:4.5.0-uvx@$old"
chart mcp-common 0.1.0 library
echo 'preset: 1' >charts/mcp-server/presets/x.yaml
echo 'preset: 2' >charts/mcp-server/presets/y.yaml
ln -s ../presets/x.yaml charts/mcp-server/ci/preset-x-values.yaml
echo 'srv v1.2.0 (kept)' >README.md
printf '#!/bin/sh\n' >scripts/tool.sh
chmod +x scripts/tool.sh
# the lister has its own test, and needs ruby for every row
cat >scripts/list-chart-images.sh <<STUB
printf '%s\n' 'alpha-mcp srv-server ghcr.io/o/srv:v1.2.0@$old' 'alpha-mcp helm-test o/gw:4.5.0-uvx@$old' \\
  'mcp-server supergateway o/gw:4.5.0-uvx@$old' \${MORE_IMAGES:+"\$MORE_IMAGES"}
STUB
cp "$proposer" scripts/propose-image-update.sh
cat >scripts/list-image-releases.sh <<'STUB'
echo "$*" >>"$LOG/listed"
[[ -z ${FAIL_LIST:-} ]] || exit 1
printf '%s\n' "${RELEASES-$DEFAULT_RELEASES}"
STUB
cat >scripts/update-chart-image.sh <<'STUB'
echo "$*" >>"$LOG/updated"
bump() { sed "s/^version: $2\$/version: $3/" "charts/$1/Chart.yaml" >"$LOG/chart" && cat "$LOG/chart" >"charts/$1/Chart.yaml"; }
link=charts/mcp-server/ci/preset-x-values.yaml
case ${UPDATE:-ok} in
  refuse)
    printf 'the major differs\n@someone ```\n# not a heading\n' >&2
    exit 1
    ;;
  nothing) exit 0 ;;
  no-version) echo more >>README.md ;;
  *)
    bump alpha-mcp 1.2.0 1.3.0
    # what a later run looks for on the branch
    echo "# $2@$3" >>charts/alpha-mcp/Chart.yaml
    printf 'notes for @nobody "quoted" \\ café\n\n' >docs/releases/alpha-mcp-1.3.0.md
    head -c 150000 /dev/zero | tr '\0' x >charts/mcp-server/presets/x.yaml
    [[ $1 != o/gw ]] || { bump mcp-server 0.8.0 0.9.0; bump mcp-common 0.1.0 0.2.0; }
    ;;
esac
case ${UPDATE:-ok} in
  symlink-to-file) rm "$link"; echo 'preset: 3' >"$link" ;;
  symlink-target) ln -sfn ../presets/y.yaml "$link" ;;
  new-symlink) ln -s ../presets/y.yaml charts/mcp-server/ci/preset-y-values.yaml ;;
  chmod) chmod +x README.md ;;
  script) echo 'exit 0' >>scripts/tool.sh ;;
  new-script) echo x >charts/new.sh; chmod +x charts/new.sh ;;
  delete) rm README.md ;;
  odd-path) echo x >'charts/a b' ;;
  binary) printf '\377\376' >charts/mcp-server/presets/y.yaml ;;
  long) seq 1 150 | sed 's/^/README.md:/' ; printf 'x%.0s' $(seq 1 400); echo ;;
  no-mentions) ;;
  *) printf 'README.md:1: srv v1.2.0 (kept) @someone\n' ;;
esac
STUB
git add -A
git commit -qm base
git init -q --template= --bare ../origin.git
git remote add origin ../origin.git
git push -q origin main
echo '[{"number":7,"title":"Image updates: ghcr.io/o/srv","user":{"login":"github-actions[bot]"}},
  {"number":9,"title":"Image updates: o/gw","user":{"login":"github-actions[bot]"}}]' >../log/issues.json
: >../log/calls
echo '[]' >../log/comments.json

# said AUTHOR UPDATED BODY: the comments on issue 7, created at 1, after one about something else
said() {
  jq -n --arg author "$1" --arg updated "$2" --arg body "$3" \
    '[{id: 1, body: "Seen: x", user: {login: "github-actions[bot]"}, created_at: "1", updated_at: "1"},
      {id: 2, body: $body, user: {login: $author}, created_at: "1", updated_at: $updated}]' >"$LOG/comments.json"
}
# issues JSON
issues() { printf '%s' "$1" >"$LOG/issues.json"; }

# run ARG...: the script in the current checkout; sets got, err and did
run() {
  local path="$tmp/bin:$PATH"
  [[ -z $FAIL_GIT ]] || path="$tmp/git-bin:$path"
  got=0
  : >"$LOG/calls"
  GITHUB_REPOSITORY="$github" PATH="$path" "$BASH" scripts/propose-image-update.sh "$@" \
    >"$dir/out" 2>"$dir/err" || got=$?
  err="$(<"$dir/err")"
  did="$(<"$LOG/calls")"
}
# expect WHAT STATUS WANT_ERR WANT_CALLS: judge the last run
expect() {
  if [[ $got != "$2" || $err != *"$3"* || $did != "$4" ]]; then
    echo "FAIL $1: want $2 '$3' calls '$4'; got ${got}: stderr '${err}' calls '${did}'"
    failures=$((failures + 1))
  fi
}
# row STATUS WANT_ERR WANT_CALLS SETUP [ARG...]: run SETUP in a fresh copy of the checkout, then the script
# with ARG (default: the server's update); expect STATUS, WANT_ERR in stderr and exactly WANT_CALLS among
# the calls that change something on GitHub.
row() {
  local status="$1" want="$2" calls="$3" setup="$4"
  shift 4
  (($#)) || set -- ghcr.io/o/srv v1.3.0 "$new"
  rm -rf "$dir/case"
  cp -R "$tmp/fixture" "$dir/case"
  cd "$dir/case/work"
  export LOG="$dir/case/log" MORE_IMAGES='' UPDATE='' FAIL_GIT='' FAIL_GH='' FAIL_COMMENT='' FAIL_LIST='' VERIFIED='' OTHER_TREE=''
  export DEFAULT_RELEASES="${2:-} $new"
  unset RELEASES
  github=o/r
  eval "$setup"
  run "$@"
  expect "${setup} $*" "$status" "$want" "$calls"
}
check() {
  if ! eval "$2"; then
    echo "FAIL $1: $2"
    failures=$((failures + 1))
  fi
}
branches() { git --git-dir="$dir/case/origin.git" for-each-ref --format='%(refname:short)' refs/heads; }
origin() { git --git-dir="$dir/case/origin.git" "$@"; }
# commit_on PARENT PATH TEXT: a commit in origin, and only there, that adds PATH with TEXT to PARENT
commit_on() {
  local blob
  GIT_INDEX_FILE="$dir/case/index" origin read-tree "$1"
  blob="$(printf '%s\n' "$3" | origin hash-object -w --stdin)"
  GIT_INDEX_FILE="$dir/case/index" origin update-index --add --cacheinfo "100644,$blob,$2"
  origin commit-tree "$(GIT_INDEX_FILE="$dir/case/index" origin write-tree)" -p "$(origin rev-parse "$1")" -m x
}
# as the workflow has it: a checkout of one commit, and a detached worktree of that
shallow() {
  git clone -q --depth=1 --branch main "file://$dir/case/origin.git" ../shallow
  git -C ../shallow worktree add -q --detach ../update HEAD
  cd ../update
}
# held TEXT [PATH]: the update's branch holds TEXT in PATH, main has moved on since, and the checkout is
# the workflow's
held() {
  origin update-ref "refs/heads/$branch" "$(commit_on main "${2:-charts/alpha-mcp/values.yaml}" "$1")"
  origin update-ref refs/heads/main "$(commit_on main later later)"
  shallow
}
# pushed TEXT: someone adds a commit to that branch, which writes TEXT over its file
pushed() {
  origin update-ref "refs/heads/$branch" "$(commit_on "$branch" charts/alpha-mcp/values.yaml "$1")"
}
tip() { origin rev-parse "$branch"; }
# pin_test IMAGE TAG [NAME]: one more image, which two charts list as NAME (default helm-test), and its issue
pin_test() {
  export MORE_IMAGES="alpha-mcp ${3:-helm-test} $1:$2@$old${nl}mcp-server ${3:-helm-test} $1:$2@$old"
  issues "[{\"number\":8,\"title\":\"Image updates: $1\",\"user\":{\"login\":\"github-actions[bot]\"}}]"
}
# pin_of TAG: one more chart, whose server o/db is pinned at TAG, and that image's issue
pin_of() {
  export MORE_IMAGES="db-mcp srv-server o/db:$1@$old"
  issues '[{"number":8,"title":"Image updates: o/db","user":{"login":"github-actions[bot]"}}]'
}

nl=$'\n'
branch=update/alpha-mcp-1.3.0
made="tree${nl}commit${nl}ref refs/heads/$branch${nl}comment 7"

# The rows run in groups, each on copies of its own, side by side: one after another is slow.
happy() {
row 0 '' "$made" ':'
check 'the branch' '[[ $(branches) == "main${nl}$branch" ]]'
check 'one commit on main' '[[ $(git --git-dir=../origin.git rev-parse "$branch^") == $(git rev-parse HEAD) ]]'
check 'the changed files' '[[ $(git --git-dir=../origin.git diff --name-status main "$branch") == "M	charts/alpha-mcp/Chart.yaml
M	charts/mcp-server/presets/x.yaml
A	docs/releases/alpha-mcp-1.3.0.md" ]]'
check 'byte for byte' 'cmp <(git --git-dir=../origin.git show "$branch:docs/releases/alpha-mcp-1.3.0.md") docs/releases/alpha-mcp-1.3.0.md'
check 'the symlink stays one' '[[ $(git --git-dir=../origin.git ls-tree "$branch" charts/mcp-server/ci/preset-x-values.yaml) == 120000* ]]'
check 'nothing is staged' 'git diff --cached --quiet'
check 'no author, committer or signature' '[[ $(jq -r "keys | join(\",\")" "$LOG/commit.json") == message,parents,tree ]]'
check 'the commit message' '[[ $(jq -r .message "$LOG/commit.json") == "feat(alpha-mcp): update srv-server to v1.3.0" ]]'
check 'the digest is looked up from the pin' '[[ $(<"$LOG/listed") == ghcr.io/o/srv:v1.2.0 ]]'
check 'the updater is run' '[[ $(<"$LOG/updated") == "ghcr.io/o/srv v1.3.0 $new" ]]'
check 'the comment' '[[ $(sed "s#(https://[^)]*)#(URL)#" "$LOG/comment") == "Prepared: \`v1.3.0\` \`$new\` on \`$branch\`

The update to \`v1.3.0\` is on the branch \`$branch\`, in one commit that GitHub reports as verified. No pull request is open yet.

Image: \`ghcr.io/o/srv\` \`v1.2.0\` to \`v1.3.0\`, digest \`$new\`

Charts:

- \`alpha-mcp\` 1.2.0 to 1.3.0

[Open the pull request](URL)

If the branch conflicts with \`main\`, because another update was merged first, delete it and the next run makes it again.

To skip this version, keep the branch: while it exists nothing more is prepared for \`1.3.0\`, but a deleted branch is made again on the next run while \`v1.3.0\` is still the newest release that has waited 7 days.

Check these lines before the merge. Each names an old version or cites the image as its source:

    README.md:1: srv v1.2.0 (kept) @someone" ]]'

# the link: the compare page of the branch, with the title and a body that follows the template
link="$(sed -n 's/^\[Open the pull request\](\(.*\))$/\1/p' "$LOG/comment")"
decode() { ruby -ruri -e 'print URI.decode_www_form_component(ARGV[0])' "$1"; }
pr_title="${link#*&title=}"
pr_body="$(decode "${link#*&body=}")"
check 'the link' '[[ $link == "https://github.com/o/r/compare/main...$branch?quick_pull=1&title="* ]]'
check 'no parenthesis or space in the link' '[[ $link != *[\(\)\ ]* ]]'
check 'the title' '[[ $(decode "${pr_title%%&body=*}") == "feat(alpha-mcp): update srv-server to v1.3.0" ]]'
check 'short enough for GitHub' '((${#link} < 6000))'
check 'it names the issue' 'grep -qx "Recorded in #7." <<<"$pr_body"'
check 'what to do on a conflict' 'grep -qxF "If the branch conflicts with \`main\`, because another update was merged first, delete it and the next run of the workflow makes it again." <<<"$pr_body"'
# other releases may still wait on the issue: nothing that GitHub reads may close it
closing='(close[sd]?|fix(es|ed)?|resolve[sd]?)[[:space:]]*:?[[:space:]]*(([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)?#[0-9]|https://github\.com/[^ ]*/issues/)'
texts="$(decode "${pr_title%%&body=*}")$nl$pr_body$nl$(jq -r .message "$LOG/commit.json")"
check 'no closing keyword' '! grep -qiE "$closing" <<<"$texts"'
while IFS= read -r line; do
  check "the template's line: $line" 'sed "s/^- \[x\]/- [ ]/" <<<"$pr_body" | grep -qxF -- "$line"'
done < <(grep -E '^(## |- \[ \] )' "$root/.github/PULL_REQUEST_TEMPLATE.md")
for line in '- [ ] `make ci` passes' '- [ ] Library (`mcp-common`) change' '- [ ] Official image verified from upstream (new chart or image change)' \
  '- [x] Chart `version` bumped (SemVer) for each changed chart (if a chart changed)' '- `alpha-mcp` 1.2.0 to 1.3.0'; do
  check "the body: $line" 'grep -qxF -- "$line" <<<"$pr_body"'
done
check 'what was not done' 'grep -qF "Not run on this branch: \`make ci\`, helm-unittest" <<<"$pr_body"'

# the next day's run takes that comment for the offer of the branch
shallow
rm "$LOG/listed" "$LOG/updated"
run ghcr.io/o/srv v1.3.0 "$new"
expect 'the run after the offer' 0 '' ''
check 'it says so' 'grep -q "holds v1.3.0 with this digest and was offered: nothing to do" "$dir/out"'

# supergateway: one branch and issue for the image of every chart, and a library change
row 0 '' "tree${nl}commit${nl}ref refs/heads/update/supergateway-4.6.0${nl}comment 9" ':' o/gw 4.6.0-uvx "$new"
check 'the commit message' '[[ $(jq -r .message "$LOG/commit.json") == "feat(charts): update supergateway to 4.6.0-uvx" ]]'
check 'the library box' 'grep -q "%5Bx%5D%20Library%20%28%60mcp-common%60%29%20change" "$LOG/comment"'
check 'every moved chart' 'grep -qx -- "- \`mcp-common\` 0.1.0 to 0.2.0" "$LOG/comment" && grep -qx -- "- \`mcp-server\` 0.8.0 to 0.9.0" "$LOG/comment"'
check 'the offer line' '[[ $(head -n 1 "$LOG/comment") == "Prepared: \`4.6.0-uvx\` \`$new\` on \`update/supergateway-4.6.0\`" ]]'
shallow
run o/gw 4.6.0-uvx "$new"
expect 'the run after the offer of supergateway' 0 '' ''

}

existing() {
local pin="  tag: \"v1.3.0@$new\"" offer="Prepared: \`v1.3.0\` \`$new\` on \`$branch\`" bot='github-actions[bot]'

# it holds the digest and was offered: nothing is looked up, changed or written
row 0 '' '' 'held "$pin"; said "$bot" 1 "$offer$nl${nl}text"; before="$(tip)"'
check 'the checkout is shallow' '[[ $(git rev-parse --is-shallow-repository) == true ]]'
check 'it says so' 'grep -q "the branch $branch holds v1.3.0 with this digest and was offered: nothing to do" "$dir/out"'
check 'the updater is not run, nor the digest looked up' '[[ ! -e $LOG/updated && ! -e $LOG/listed ]]'
check 'the branch is left as it was' '[[ $(tip) == "$before" ]]'

# it holds the digest and no comment offered it: a short one does, once
short="$offer

The branch \`$branch\` holds \`v1.3.0\` with this digest, but no comment here offered it. [Compare it with \`main\`](https://github.com/o/r/compare/main...$branch).

Delete the branch and the next run prepares it again, with the full comment."
row 0 '' 'comment 7' 'held "$pin"; before="$(tip)"'
check 'the short comment' '[[ $(<"$LOG/comment") == "$short" ]]'
check 'the digest is looked up first' '[[ $(<"$LOG/listed") == ghcr.io/o/srv:v1.2.0 ]]'
check 'the updater is not run' '[[ ! -e $LOG/updated ]]'
check 'the branch is left as it was' '[[ $(tip) == "$before" ]]'
run ghcr.io/o/srv v1.3.0 "$new"
expect 'the run after the short comment' 0 '' ''
# what is not the offer of this branch, tag and digest by the workflow
for other in '"stranger" 1 "$offer$nl"' '"$bot" 2 "$offer$nl"' '"$bot" 1 "${offer/alpha-mcp-1.3.0/alpha-mcp-1.4.0}$nl"' \
  '"$bot" 1 "${offer/v1.3.0/v1.3.1}$nl"' '"$bot" 1 "${offer/$new/$old}$nl"' '"$bot" 1 "see $offer$nl"' \
  '"$bot" 1 "quoted$nl$offer$nl"' '"$bot" 1 "${offer}x$nl"'; do
  row 0 '' 'comment 7' "held \"\$pin\"; said $other"
  check "$other: the short comment" '[[ $(<"$LOG/comment") == "$short" ]]'
done
# a new issue, after the one that had the offer was closed
row 0 '' 'comment 11' 'held "$pin"; said "$bot" 1 "$offer$nl"; issues "[{\"number\":11,\"title\":\"Image updates: ghcr.io/o/srv\",\"user\":{\"login\":\"$bot\"}}]"'
# the pin may be in any file under charts/
row 0 '' 'comment 7' 'held "image: ghcr.io/o/srv:v1.3.0@$new" charts/mcp-server/presets/x.yaml'
check 'the short comment' '[[ $(<"$LOG/comment") == "$short" ]]'

# it holds another digest of the tag: said once, and the run passes
other="The branch \`$branch\` does not hold \`v1.3.0\` with the digest that has now waited 7 days, \`$new\`: the tag moved after the branch was made, or the branch was changed. Do not merge it.

Delete the branch and the next run makes it again from \`main\`. Keep it to skip version \`1.3.0\`."
row 0 '' 'comment 7' 'held "  tag: \"v1.3.0@$old\""; said "$bot" 1 "$offer$nl"; before="$(tip)"'
check 'the comment' '[[ $(<"$LOG/comment") == "$other" ]]'
check 'the digest is looked up first' '[[ $(<"$LOG/listed") == ghcr.io/o/srv:v1.2.0 ]]'
check 'the updater is not run' '[[ ! -e $LOG/updated ]]'
run ghcr.io/o/srv v1.3.0 "$new"
expect 'the second run on another digest' 0 '' ''
check 'the branch is left as it was' '[[ $(tip) == "$before" && $(branches) == "main${nl}$branch" ]]'
# the same text by someone else, or edited, does not count
for author in 'stranger 1' '"$bot" 2'; do
  row 0 '' 'comment 7' "held \"v1.3.0@\$old\"; said $author \"\$other\""
done
# the digest under another tag, another tag's digest and a file outside charts/ do not count
for text in '"v1.2.0@$new"' '"v1.3.0@$old v1.4.0@$new"' '"$pin" README.md' '"$pin" docs/releases/x.md'; do
  row 0 '' 'comment 7' "held $text"
  check "$text: another digest" '[[ $(<"$LOG/comment") == "$other" ]]'
done

# someone pushed to the branch: what it holds now decides
row 0 '' '' 'held "$pin"; pushed "$pin # checked"; said "$bot" 1 "$offer$nl"; before="$(tip)"'
check 'the branch is left as it was' '[[ $(tip) == "$before" ]]'
row 0 '' 'comment 7' 'held "$pin"; pushed "$pin # checked"'
check 'the short comment' '[[ $(<"$LOG/comment") == "$short" ]]'
row 0 '' 'comment 7' 'held "$pin"; pushed "v1.3.0@$old"; said "$bot" 1 "$offer$nl"'
check 'the other comment' '[[ $(<"$LOG/comment") == "$other" ]]'

# nothing is said on a branch or an issue that cannot be read, nor on a digest that has gone
for text in '"$pin"' '"v1.3.0@$old"'; do
  row 1 "cannot fetch $branch" '' "held $text; FAIL_GIT=fetch"
  row 1 "cannot search $branch" '' "held $text; FAIL_GIT=grep"
  row 1 'cannot list the comments of issue 7' '' "held $text; FAIL_GH=comments"
  row 1 'there is no open issue' '' "held $text; issues '[]'"
  row 1 'not listed with the digest' '' "held $text; export RELEASES='v1.3.0 $old'"
  row 1 'cannot look the digest up again' '' "held $text; FAIL_LIST=1"
  row 1 'cannot comment on issue 7' 'comment 7' "held $text; FAIL_COMMENT=1"
  check "$text: the branch stays" '[[ $(branches) == "main${nl}$branch" ]]'
done

}

lookups() {
# another branch is not that one
row 0 '' "$made" 'git push -q origin "main:refs/heads/$branch-old" "main:refs/heads/x/$branch"'
# a lookup that fails is not "no such branch"
row 1 'cannot tell whether' '' 'FAIL_GIT=branch'
check 'the updater is not run' '[[ ! -e $LOG/updated ]]'

# only a clean checkout at the head of main
row 1 'the checkout has changes' '' 'echo x >>README.md'
row 1 'the checkout has changes' '' 'echo x >untracked'
row 1 'not at the head of main' '' 'git commit -q --allow-empty -m ahead'
row 1 'cannot look up main' '' 'FAIL_GIT=main'

# the digest is looked up once more
for releases in "v1.3.0 $old" '' "v1.4.0 $new" "v1.3.0 $new-moved" "v1.3.0-x $new"; do
  row 1 'not listed with the digest' '' "export RELEASES='$releases'"
  check "$releases: the updater is not run" '[[ ! -e $LOG/updated ]]'
done
row 1 'cannot look the digest up again' '' 'FAIL_LIST=1'
# among several releases
row 0 '' "$made" "export RELEASES='v1.3.0 $new${nl}v1.4.0 $old'"

}

issue_and_updater() {
# only the bot's own open issue
row 1 'there is no open issue' '' "issues '[]'"
for other in '"login":"stranger"}' '"login":"github-actions[bot]"},"pull_request":{}'; do
  row 1 'there is no open issue' '' "issues '[{\"number\":7,\"title\":\"Image updates: ghcr.io/o/srv\",\"user\":{$other}]'"
done
# on the second page
row 0 '' "${made/comment 7/comment 8}" "issues '[{\"number\":5,\"title\":\"x\",\"user\":{\"login\":\"github-actions[bot]\"}},{\"number\":8,\"title\":\"Image updates: ghcr.io/o/srv\",\"user\":{\"login\":\"github-actions[bot]\"}}]'"
row 1 'cannot list the open issues' '' 'FAIL_GH=list'

# the updater refuses: its reason goes on the issue, as text only, and nothing else is made
row 1 'the updater refused' 'comment 7' 'UPDATE=refuse'
check 'the reason' '[[ $(<"$LOG/comment") == "The update to \`v1.3.0\` (\`$new\`) was not prepared. The updater said:

    the major differs
    @someone \`\`\`
    # not a heading" ]]'
# said once: only the bot's unedited comment with the very same text counts, on any page
refusal="$(<"$LOG/comment")" bot='github-actions[bot]'
row 1 'the updater refused' '' 'UPDATE=refuse; said "$bot" 1 "$refusal"'
for other in '"$bot" 1 "${refusal/major/minor}"' '"$bot" 1 "${refusal/$new/$old}"' \
  'stranger 1 "$refusal"' '"$bot" 2 "$refusal"'; do
  row 1 'the updater refused' 'comment 7' "UPDATE=refuse; said $other"
done
row 1 'cannot list the comments of issue 7' '' 'UPDATE=refuse; FAIL_GH=comments'
row 1 'the updater refused' 'comment 7' 'UPDATE=refuse; FAIL_COMMENT=1'

# a long list is cut, and no list is said to be none
row 0 '' "$made" 'UPDATE=long'
check 'the list is cut' 'grep -qx "    (51 more lines: see the log of the run)" "$LOG/comment" && (($(grep -c "^    README" "$LOG/comment") == 100))'
row 0 '' "$made" 'UPDATE=no-mentions'
check 'no mentions' '[[ $(tail -n 1 "$LOG/comment") == "No other line names the old version." ]]'

}

files() {
# only ordinary files may be added or changed
for update in symlink-to-file symlink-target new-symlink chmod script new-script delete; do
  row 1 'only ordinary files' '' "UPDATE=$update"
done
row 1 'not a path an update changes' '' 'UPDATE=odd-path'
row 1 'changed nothing' '' 'UPDATE=nothing'
row 1 'moved no chart version' '' 'UPDATE=no-version'

# the tree must be git's own
row 1 'not the one git has' 'tree' 'OTHER_TREE=1'
row 1 'not the one git has' 'tree' 'UPDATE=binary'
row 1 'cannot create the tree' '' 'FAIL_GH=tree'
}

commits() {
# an unverified commit gets no branch and no comment
for verified in false '"true"' null; do
  row 1 'does not report the commit as verified' "tree${nl}commit" "VERIFIED='$verified'"
  check "$verified: no branch" '[[ $(branches) == main ]]'
done
row 1 'cannot create the commit' 'tree' 'FAIL_GH=commit'
row 1 'cannot create the branch' "tree${nl}commit" 'FAIL_GH=ref'

# without its comment the branch is deleted, so that the next run tries again
row 1 'deleted the branch' "$made${nl}delete refs/heads/$branch" 'FAIL_COMMENT=1'
check 'no branch is left' '[[ $(branches) == main ]]'
row 1 'delete it by hand' "$made${nl}delete refs/heads/$branch" 'FAIL_COMMENT=1; FAIL_GH=delete'

# arguments
for args in "o/srv v1.3.0" "O/srv v1.3.0 $new" "o/srv? v1.3.0 $new" "o/srv latest $new" "o/srv v1.3 $new" \
  "o/srv v1.3.0 sha256:abc" "o/srv v1.3.0 $(sha A)" "o/srv v1.3.0 $new x"; do
  # shellcheck disable=SC2086 # the words are the arguments
  row 1 'propose-image-update:' '' ':' $args
done
row 1 'no chart pins' '' ':' o/other v1.3.0 "$new"
row 1 'pin ghcr.io/o/srv differently' '' "MORE_IMAGES='beta-mcp srv-server ghcr.io/o/srv:v1.1.0@$old'"
row 1 'more than one chart pins' '' "MORE_IMAGES='beta-mcp srv-server ghcr.io/o/srv:v1.2.0@$old'"
row 1 'cannot list the images' '' 'echo "exit 1" >scripts/list-chart-images.sh; git commit -qam broken; git push -q origin main'
row 1 'GITHUB_REPOSITORY is not set' '' 'github='

}

dated() {
local tag=3.7.0-2027-01-02 branch=update/db-mcp-3.7.0
# the branch is named for the version alone
row 0 '' "tree${nl}commit${nl}ref refs/heads/$branch${nl}comment 8" 'pin_of 3.6.0-2026-12-28' o/db "$tag" "$new"
check 'the branch' '[[ $(branches) == "main${nl}$branch" ]]'
check 'the digest is looked up from the dated pin' '[[ $(<"$LOG/listed") == o/db:3.6.0-2026-12-28 ]]'
check 'the updater gets the whole tag' '[[ $(<"$LOG/updated") == "o/db $tag $new" ]]'
check 'the commit message' '[[ $(jq -r .message "$LOG/commit.json") == "feat(db-mcp): update srv-server to $tag" ]]'
check 'the offer line' '[[ $(head -n 1 "$LOG/comment") == "Prepared: \`$tag\` \`$new\` on \`$branch\`" ]]'
shallow
run o/db "$tag" "$new"
expect 'the run after the offer of a dated tag' 0 '' ''
# the version with another date in the list is not the tag that waited
row 1 'not listed with the digest' '' "pin_of 3.6.0-2026-12-28; export RELEASES='3.7.0-2027-01-03 $new'" o/db "$tag" "$new"
for bad in 3.7.0-2027-13-01 3.7.0-2027-00-01 3.7.0-2027-01-00 3.7.0-2027-01-32 3.7.0-20270102 3.7.0-2027-01-02-r1 \
  3.7.0-r0 3.7.0-r01 3.7.0-rc1; do
  row 1 'the tag is not [v]X.Y.Z, [v]X.Y.Z-<letters>, [v]X.Y.Z-r<N> or' '' 'pin_of 3.6.0-2026-12-28' o/db "$bad" "$new"
  row 1 'the pinned tag is not [v]X.Y.Z, [v]X.Y.Z-<letters>, [v]X.Y.Z-r<N> or' '' "pin_of $bad" o/db "$tag" "$new"
done

}

rebuilds() {
# each rebuild has a branch of its own, so a rebuild of a version that has a branch is prepared
local branch=update/db-mcp-0.25.2-r2 next=update/db-mcp-0.25.2-r3
row 0 '' "tree${nl}commit${nl}ref refs/heads/$branch${nl}comment 8" 'pin_of 0.25.2-r1' o/db 0.25.2-r2 "$new"
check 'the branch' '[[ $(branches) == "main${nl}$branch" ]]'
check 'the updater gets the whole tag' '[[ $(<"$LOG/updated") == "o/db 0.25.2-r2 $new" ]]'
check 'the commit message' '[[ $(jq -r .message "$LOG/commit.json") == "feat(db-mcp): update srv-server to 0.25.2-r2" ]]'
check 'the offer line' '[[ $(head -n 1 "$LOG/comment") == "Prepared: \`0.25.2-r2\` \`$new\` on \`$branch\`" ]]'
check 'what a kept branch skips' 'grep -qF "nothing more is prepared for \`0.25.2-r2\`" "$LOG/comment"'
shallow
run o/db 0.25.2-r2 "$new"
expect 'the run after the offer of a rebuild' 0 '' ''
export DEFAULT_RELEASES="0.25.2-r3 $new"
run o/db 0.25.2-r3 "$new"
expect 'the next rebuild' 0 '' "tree${nl}commit${nl}ref refs/heads/$next${nl}comment 8"
check 'two branches' '[[ $(branches) == "main${nl}$branch${nl}$next" ]]'
# the branch named for the version alone is another one
row 0 '' "tree${nl}commit${nl}ref refs/heads/$branch${nl}comment 8" \
  'pin_of 0.25.2-r1; git push -q origin main:refs/heads/update/db-mcp-0.25.2' o/db 0.25.2-r2 "$new"
row 1 'not listed with the digest' '' "pin_of 0.25.2-r1; export RELEASES='0.25.2-r3 $new'" o/db 0.25.2-r2 "$new"

# A helm test image that is not supergateway is named for itself, whichever charts list it: one issue and
# branch, and a change of every chart
local test_branch=update/helm-test-node-24.24.0-r2
local made_test="tree${nl}commit${nl}ref refs/heads/$test_branch${nl}comment 8"
row 0 '' "$made_test" 'pin_test ghcr.io/o/images/helm-test-node 24.24.0-r1' \
  ghcr.io/o/images/helm-test-node 24.24.0-r2 "$new"
check 'the commit message' '[[ $(jq -r .message "$LOG/commit.json") == "feat(charts): update helm-test-node to 24.24.0-r2" ]]'
check 'the offer line' '[[ $(head -n 1 "$LOG/comment") == "Prepared: \`24.24.0-r2\` \`$new\` on \`$test_branch\`" ]]'
# also when one chart alone lists it
row 0 '' "$made_test" 'pin_test ghcr.io/o/images/helm-test-node 24.24.0-r1
  export MORE_IMAGES="alpha-mcp helm-test ghcr.io/o/images/helm-test-node:24.24.0-r1@$old"' \
  ghcr.io/o/images/helm-test-node 24.24.0-r2 "$new"
check 'the commit message' '[[ $(jq -r .message "$LOG/commit.json") == "feat(charts): update helm-test-node to 24.24.0-r2" ]]'
# supergateway keeps its name: as the server image alone, as the helm test image alone and as both
for as in supergateway helm-test; do
  row 0 '' "tree${nl}commit${nl}ref refs/heads/update/supergateway-4.6.0${nl}comment 8" \
    "pin_test o/x/supergateway 4.5.0-uvx $as" o/x/supergateway 4.6.0-uvx "$new"
  check "$as: the commit message" '[[ $(jq -r .message "$LOG/commit.json") == "feat(charts): update supergateway to 4.6.0-uvx" ]]'
done
row 0 '' "tree${nl}commit${nl}ref refs/heads/update/supergateway-4.6.0${nl}comment 9" \
  'export MORE_IMAGES="mcp-server supergateway o/gw:4.5.0-uvx@$old"' o/gw 4.6.0-uvx "$new"
# an image that is neither is one chart's own, and two charts cannot share it
row 1 'more than one chart pins' '' 'pin_test o/x/other 1.0.0 other-server' o/x/other 1.1.0 "$new"
# a name that cannot be a branch is refused
row 1 'not a chart or image name' '' 'pin_test o/x/test_node 1.0.0' o/x/test_node 1.1.0 "$new"


}

pids=()
groups='happy existing lookups issue_and_updater files commits dated rebuilds'
for group in $groups; do
  (
    dir="$tmp/$group"
    mkdir "$dir"
    "$group"
  ) >"$tmp/$group.log" 2>&1 &
  pids+=($!)
done
index=0
for group in $groups; do
  # a group that stops early has failed, whatever it printed
  wait "${pids[$index]}" || { echo "FAIL the $group rows stopped early" >>"$tmp/$group.log"; }
  index=$((index + 1))
  cat "$tmp/$group.log"
  failures=$((failures + $(grep -c '^FAIL' "$tmp/$group.log" || true)))
done

# The workflow's step: each ready image in a worktree of its own; one that fails stops no other.
workflow="$root/.github/workflows/chart-image-updates.yaml"
step() { # JOB NAME
  ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["jobs"][ARGV[1]]["steps"].find { |s| s["name"] == ARGV[2] }["run"]' \
    "$workflow" "$1" "$2"
}
step propose 'Prepare each update' >"$tmp/propose-step.sh"
rm -rf "$tmp/step"
mkdir -p "$tmp/step/work/scripts" "$tmp/step/runner"
cd "$tmp/step/work"
git init -q --template= -b main
cat >scripts/propose-image-update.sh <<'STUB'
echo "$* in ${PWD##*/}" >>"$CALLED"
[[ ! -e dirty ]] || exit 9
: >dirty
[[ $1 != o/b ]]
STUB
git add -A
git commit -qm base
got=0
CALLED="$tmp/step/called" RUNNER_TEMP="$tmp/step/runner" READY="o/a v1.1.0 $new
o/b v2.1.0 $new
o/c v3.1.0 $new
" bash -e "$tmp/propose-step.sh" >"$tmp/out" 2>&1 || got=$?
check 'a failed image fails the step' '((got == 1))'
check 'it is named' 'grep -q "::error::cannot prepare the update of o/b" "$tmp/out"'
check 'each in a clean worktree' '[[ $(<"$tmp/step/called") == "o/a v1.1.0 $new in update-1
o/b v2.1.0 $new in update-2
o/c v3.1.0 $new in update-3" ]]'

# The report: fail if any job failed, pass only if all did their work, else leave the issue as it is.
step report Report >"$tmp/report-step.sh"
mkdir -p "$tmp/report/scripts"
cd "$tmp/report"
echo 'echo "$1|$3"' >scripts/report-scheduled-failure.sh
while read -r list record propose want; do
  got="$(LIST=$list RECORD=$record PROPOSE=$propose RUN_URL=u bash -e "$tmp/report-step.sh")"
  check "report $list $record $propose" '[[ $got == "Chart image updates failed|$want" ]]'
done <<'TABLE'
success success success pass
success success skipped pass
failure success success fail
success failure skipped fail
success success failure fail
failure success cancelled fail
cancelled success success cancelled
success cancelled skipped cancelled
success success cancelled cancelled
skipped skipped skipped cancelled
TABLE

if ((failures)); then
  echo "test-propose-image-update: ${failures} failed"
  exit 1
fi
echo "test-propose-image-update: all passed"
