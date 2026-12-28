#!/usr/bin/env bash
# Tests for scripts/check-hardened-images.sh, on fake images in a throwaway git repository. Also
# checks that the two workflows which run the helper images pin the same ones.
# CHECKER=/path runs them against another copy.
# shellcheck disable=SC2016 # each row's change is eval'd inside its fixture
set -euo pipefail

scripts="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
checker="${CHECKER:-$scripts/check-hardened-images.sh}"
workflows="$scripts/../.github/workflows"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/check-hardened-images.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

digest="sha256:$(printf 'a%.0s' {1..64})"
label='org.opencontainers.image.version'

# image NAME VERSION: images/NAME, correct, with tag VERSION-r1
image() {
  mkdir -p "images/$1"
  printf '%s\n' "$2-r1" >"images/$1/tag"
  printf '%s\n' \
    "# FROM a comment is not an instruction" \
    "FROM ghcr.io/octo/$1:$2@$digest AS upstream" \
    "FROM alpine:3.25@$digest AS rootfs" \
    "RUN set -eu; \\" \
    '    # a comment in a continued line' \
    '    mkdir /rootfs' \
    'COPY --from=upstream /app /rootfs/app' \
    'FROM scratch' \
    "LABEL $label=\"$2-r1\" \\" \
    '      org.opencontainers.image.licenses="MIT"' \
    'COPY --from=rootfs /rootfs /' \
    'USER 10001:10001' \
    'ENTRYPOINT ["demo"]' >"images/$1/Dockerfile"
}
# swap OLD NEW: replace a text in the demo Dockerfile, failing if it is not there
swap() {
  ruby -e 'path, old, new = ARGV; text = File.read(path); abort "no #{old}" unless text.include?(old)
    File.write(path, text.sub(old) { new })' images/demo/Dockerfile "$1" "$2"
}
append() { printf '%s\n' "$@" >>images/demo/Dockerfile; }
# prepend TEXT: TEXT, with its \n escapes, becomes the first lines of the demo Dockerfile
prepend() {
  { printf '%b\n' "$1" && cat images/demo/Dockerfile; } >"$tmp/prepended"
  cp "$tmp/prepended" images/demo/Dockerfile
}
commit() {
  git add -A
  git commit -qm "$1"
}
# bump N: give the demo image the tag 1.2.3-r<N>, in its tag file and its label
bump() {
  echo "1.2.3-r$1" >images/demo/tag
  ruby -e 'path, n = ARGV; text = File.read(path); abort "no tag" unless text.sub!(/1\.2\.3-r\d+"/, "1.2.3-r#{n}\"")
    File.write(path, text)' images/demo/Dockerfile "$1"
}
# on_main CHANGE: commit CHANGE to main, leaving the branch behind it
on_main() {
  git checkout -q main
  eval "$1"
  commit on-main
  git checkout -q change
}
# published: main raises the image to r2 with a change, and the branch starts from there
published() {
  on_main 'bump 2; append "ENV A=b"'
  git merge -q --ff-only main
}

# fixture: images/demo on main, checked out on a branch
fixture() {
  cd "$tmp"
  rm -rf work
  git init -q -b main work
  cd work
  image demo 1.2.3
  echo unrelated >README.md
  commit base
  git checkout -q -b change
}

# row STATUS WANT CHANGE [ARG...]: apply CHANGE to a good tree, then run with ARG. Status 0: stdout is
# exactly WANT. Otherwise stderr contains WANT and stdout is empty.
row() {
  local status="$1" want="$2" change="$3" out err got=0 ok=1
  shift 3
  fixture
  eval "$change"
  out="$(PATH="${run_path:-$PATH}" "$BASH" "$checker" "$@" 2>"$tmp/err")" || got=$?
  err="$(<"$tmp/err")"
  if [[ $status == 0 ]]; then
    [[ $got == 0 && $out == "$want" ]] || ok=0
  else
    [[ $got == "$status" && $err == *"$want"* && -z $out ]] || ok=0
  fi
  if ((!ok)); then
    echo "FAIL ${change} $*: want ${status} '${want}', got ${got}: stdout '${out}' stderr '${err}'"
    failures=$((failures + 1))
  fi
}

nl=$'\n'
good='demo:1.2.3-r1'
unpinned='must be <repository>:<tag>@sha256:<digest>'
user='must set USER 10001:10001'

row 0 "$good" ':'
row 0 "$good${nl}other:2.0.0-r1" 'image other 2.0.0'
row 0 'demo:1.2.3-r12' 'echo 1.2.3-r12 >images/demo/tag; swap "1.2.3-r1\"" "1.2.3-r12\""'
row 0 "$good" 'printf 1.2.3-r1 >images/demo/tag'
row 0 "$good" 'swap "demo:1.2.3@" "demo:1.2.3-alpine3.25@"'
row 0 "$good" 'swap "FROM ghcr.io/" "FROM --platform=linux/amd64 localhost:5000/"'
row 0 "$good" 'swap "FROM scratch" "FROM upstream AS again${nl}FROM scratch"'
row 0 "$good" 'swap "--from=upstream" "--from=0"'
row 0 "$good" 'swap "--from=upstream" "--from=busybox:1.0@$digest"'

# tag file
for bad in '1.2.3' '1.2-r1' '1.2.3-r0' '1.2.3-r' 'v1.2.3-r1' '1.2.3-r1 ' '1.2.3-r1\n1.2.3-r2' ''; do
  row 1 'must be one line, X.Y.Z-r<N>' "printf '${bad}' >images/demo/tag"
done
row 1 'images/demo/tag: missing' 'rm images/demo/tag'
row 1 'images/demo/Dockerfile: missing' 'rm images/demo/Dockerfile'
row 1 '1.2.4 is not the version of the first FROM' 'echo 1.2.4-r1 >images/demo/tag'
row 1 '1.2.3 is not the version of the first FROM' 'swap "demo:1.2.3@" "demo:1.2.30@"'
row 1 '1.2.3 is not the version of the first FROM' 'swap "demo:1.2.3@" "demo:11.2.3@"'
row 1 "label $label must be 1.2.3-r1" 'swap "1.2.3-r1\"" "1.2.3-r2\""'
row 1 "label $label must be 1.2.3-r1" 'swap "$label=" "other="'

# FROM and --from
row 1 "$unpinned" 'swap "demo:1.2.3@$digest" "demo:1.2.3"'
row 1 "$unpinned" 'swap "demo:1.2.3@$digest" "demo@$digest"'
row 1 "$unpinned" 'swap "demo:1.2.3@$digest" "demo:1.2.3@sha256:abc"'
row 1 "$unpinned" 'swap "FROM alpine:3.25@$digest" "FROM alpine"'
row 1 "$unpinned" 'swap "FROM alpine:3.25@$digest" "from localhost:5000/alpine@$digest"'
row 1 "$unpinned" 'swap "FROM alpine:3.25@$digest" "FROM \${BASE}"'
row 1 "$unpinned" 'swap "AS rootfs" "AS rootfs${nl}FROM later AS x${nl}FROM upstream AS later"'
row 1 'must be an earlier stage or a pinned image' 'swap "--from=upstream" "--from=busybox:1.0"'
row 1 'must be an earlier stage or a pinned image' 'swap "--from=rootfs" "--from=nothing"'
row 1 'must be an earlier stage or a pinned image' 'swap "--from=upstream" "--from=1"'
row 1 'no FROM' 'echo "# empty" >images/demo/Dockerfile'
for stage in scratch Scratch; do
  row 1 'no stage may be named scratch' \
    "swap 'FROM scratch' \"FROM alpine:3.25@\$digest AS $stage\${nl}FROM scratch\""
done

# parser directives
directive='no parser directive'
for line in '# syntax=docker/dockerfile:1' '#syntax = docker/dockerfile:1' '  # SYNTAX=x' '# escape=`' \
  '# check=skip=all' '// syntax=x' '{"syntax": "x"}' '#!/bin/sh\n# syntax=x' '\0357\0273\0277# syntax=x'; do
  row 1 "$directive" "prepend '$line'"
done
row 0 "$good" 'prepend "# The demo image. Its syntax = plain."'
row 0 "$good" 'prepend "#!/bin/sh"'
# Docker reads directives only from the top
row 0 "$good" 'prepend "# the demo image\n# syntax=x"'

# heredocs and ADD
row 1 'RUN: no heredocs' 'swap "RUN set -eu; \\" "RUN <<EOF${nl}true${nl}EOF${nl}RUN set -eu; \\"'
row 1 'RUN: no heredocs' 'swap "RUN set -eu; \\" "RUN cat <<-\"END\" >/x${nl}END${nl}RUN set -eu; \\"'
row 1 'COPY: no heredocs' 'append "COPY <<EOF /x" "text" "EOF"'
row 1 'no ADD: use COPY' 'append "ADD app /app"'
row 1 'no ADD: use COPY' 'swap "COPY --from=upstream" "add --chown=0:0 https://example.com/x /x${nl}COPY --from=upstream"'
row 1 'no ADD: use COPY' 'append "ONBUILD ADD app /app"'
# an escaped backslash does not continue a line
row 1 'no ADD: use COPY' 'append "ENV A=b\\\\" "ADD app /app"'
row 0 "$good" 'append "ENV ADD=yes"'

# --mount
mount() { swap "RUN set -eu" "RUN $1 set -eu"; }
source='must be an earlier stage or a pinned image'
for flag in '--mount=type=bind,from=busybox:1.0,target=/x' '--mount=from=nothing,target=/x' \
  '--mount=type=bind,from=rootfs,target=/x' '--mount=type=bind,from=1,target=/x' \
  '--mount=type=bind,from=$SOURCE,target=/x' '--mount=type=bind,"From=busybox:1.0",target=/x' \
  '"--mount=type=bind,from=busybox:1.0"' '--mount=type=cache,target=/c --mount=from=busybox@$digest'; do
  row 1 "$source" "mount '$flag'"
done
row 1 "$source" 'append "ONBUILD RUN --mount=from=busybox:1.0 true"'
row 0 "$good" 'mount "--mount=type=bind,from=busybox:1.0@$digest,target=/x"'
row 0 "$good" 'mount "--mount=type=bind,from=upstream,target=/x"'
row 0 "$good" 'mount "--mount=type=bind,from=0,target=/x"'
row 0 "$good" 'mount "--mount=type=cache,target=/c"'
row 1 "$source" 'swap "COPY --from=upstream" "COPY \"--from=busybox:1.0\""'
# an empty line does not end a continued instruction
row 1 "$source" 'swap "COPY --from=upstream" "COPY \\${nl}${nl}--from=busybox:1.0"'

# one version label
once="the label $label must be set once"
row 1 "$once" 'append "LABEL $label=\"9.9.9-r1\""'
row 1 "$once" 'append "LABEL $label 9.9.9-r1"'
row 1 "$once" 'append "LABEL \"$label\"=9.9.9-r1"'
row 1 "$once" 'swap "$label=\"1.2.3-r1\"" "$label=\"1.2.3-r1\" $label=\"9.9.9-r1\""'
row 0 "$good" 'append "LABEL $label.source=x"'

# a label's key is written out; its value may hold a variable
for line in 'LABEL $KEY=x' 'LABEL a=1 "org.$KEY"=2' 'LABEL ${KEY} x' 'ONBUILD LABEL $KEY=x'; do
  row 1 'no $ in the key of a label' "append '$line'"
done
row 0 "$good" 'append "LABEL a=\"\$B\" c=\$D" "LABEL e \$F"'

# final stage
row 1 'final stage must be FROM scratch' 'append "FROM rootfs" "USER 10001:10001" "LABEL $label=1.2.3-r1"'
row 1 "$user" 'swap "USER 10001:10001" "USER 0"'
row 1 "$user" 'swap "USER 10001:10001" "USER 10001"'
row 1 "$user" 'swap "USER 10001:10001" "#"'
row 1 "$user" 'append "USER root"'
row 1 'must not RUN' 'append "RUN true"'
row 1 'ENTRYPOINT must be in exec form' 'swap "ENTRYPOINT [\"demo\"]" "ENTRYPOINT demo"'
row 1 'CMD must be in exec form' 'append "CMD demo --all"'

# every image is checked
row 1 'images/other/tag: missing' 'image other 2.0.0; rm images/other/tag'
row 1 'no image folders' 'rm -rf images'
row 1 'usage:' ':' main extra

# with a base ref, a tag that a commit of it used keeps the folder of that commit
used='used the tag 1.2.3-r1 with other contents: raise r<N>'
used2='used the tag 1.2.3-r2 with other contents: raise r<N>'
row 0 "$good" ':' main
row 0 "$good" 'echo more >>README.md; commit other' main
row 0 'demo:1.2.3-r2' 'bump 2; commit bump' main
row 0 'demo:1.2.3-r2' 'bump 2' main
row 1 "$used" 'append "ENV A=b"; commit edit' main
row 1 "$used" 'append "ENV A=b"' main
row 1 "$used" 'append "ENV A=b"; git add -A' main
row 1 "$used" 'echo note >images/demo/extra; commit file' main
row 1 "$used" 'echo note >images/demo/extra' main
row 1 "$used" 'rm images/demo/tag; printf 1.2.3-r1 >images/demo/tag; commit newline' main
row 0 "$good${nl}other:2.0.0-r1" 'image other 2.0.0; commit new' main
row 0 "$good" 'append "ENV A=b"; commit edit'
# the branch's own commits are not published, so they do not count
row 0 'demo:1.2.3-r2' 'bump 2; commit bump; append "ENV A=b"; commit edit' main

# a reused tag: r2, then r1 again, then a different r2
revert='published; git checkout -q HEAD~1 -- images; commit revert; git checkout -q main; git merge -q --ff-only change'
revert+='; git checkout -q change'
row 1 "$used2" "$revert"'; bump 2; append "ENV A=c"; commit again' main
row 1 "$used2" "$revert"'; bump 2; append "ENV A=c"' main
row 0 'demo:1.2.3-r2' "$revert"'; bump 2; append "ENV A=b"; commit same' main
row 0 'demo:1.2.3-r3' "$revert"'; bump 3; append "ENV A=c"; commit next' main
# a true revert, committed or not
row 0 "$good" 'published; git checkout -q HEAD~1 -- images; commit revert' main
row 0 "$good" 'published; git checkout -q HEAD~1 -- images' main
# back to r2: a file that r3 removed is there again, not yet added
row 0 'demo:1.2.3-r2' 'on_main "echo x >images/demo/extra; bump 2"; git merge -q --ff-only main;
  on_main "git rm -q images/demo/extra; bump 3"; git merge -q --ff-only main;
  git checkout -q HEAD~1 -- images/demo/tag images/demo/Dockerfile; echo x >images/demo/extra' main
# what is staged does not count, only the files
row 1 "$used" 'append "ENV A=b"; git add -A; git checkout -q HEAD -- images; append "ENV A=c"' main
row 1 "$used" 'published; git checkout -q HEAD~1 -- images; append "ENV A=c"; commit partly' main
# an image that was removed and comes back
removed='on_main "git rm -qr images/demo; image other 2.0.0"; git merge -q --ff-only main'
both="$good${nl}other:2.0.0-r1"
row 0 "$both" "$removed; image demo 1.2.3" main
row 1 "$used" "$removed"'; image demo 1.2.3; append "ENV A=c"' main
# a commit that reached the base through a merge counts, even if the merge dropped its change
row 1 "$used2" 'git checkout -q -b side main; bump 2; append "ENV A=b"; commit side; git checkout -q main;
  git merge -q -s ours --no-edit side; git checkout -q change; bump 2; append "ENV A=c"' main

# a branch behind its base: what it did not touch passes, and a tag the base has used since is taken
row 0 "$good" 'on_main "bump 2; append \"ENV A=b\""' main
row 1 "$used2" 'on_main "bump 2; append \"ENV A=b\""; bump 2; append "ENV A=c"; commit mine' main
row 1 "$used" 'on_main "bump 2; append \"ENV A=b\""; append "ENV A=c"; commit mine' main
# a base that changed the folder and kept the tag has used it for both
row 1 "$used" 'on_main "append \"ENV A=b\""' main

# what cannot be read fails
row 1 'no commit named nothing' ':' nothing
row 1 'no commit named' ':' ''
row 1 'a shallow clone hides the tags used before' \
  'git clone -q --depth 1 --no-single-branch "file://$PWD" ../shallow; cd ../shallow; rm -rf ../work' origin/main
row 1 'git cat-file failed' 'rm -f ".git/objects/$(git rev-parse main:images/demo/tag | sed "s|^..|&/|")"' main

# the message names the commit that used the tag
fixture
append 'ENV A=b'
err="$("$BASH" "$checker" main 2>&1)" && err="passed: $err"
want="images/demo: commit $(git rev-parse --short=12 main) of main $used"
if [[ $err != "$want" ]]; then
  echo "FAIL names the commit: want '${want}', got '${err}'"
  failures=$((failures + 1))
fi

mkdir "$tmp/empty"
run_path="$tmp/empty"
row 1 'ruby not found' ':'

# The publish rehearsal in lint-test.yaml runs with the publish workflow's QEMU and BuildKit.
# helper_pins WORKFLOW: the binfmt and BuildKit images that it names
helper_pins() {
  grep -Eo '[a-z0-9./]*(tonistiigi/binfmt|moby/buildkit)[:@][^[:space:]"]+' "$1" | sort -u
}
# same_pins WORKFLOW WORKFLOW: both name one binfmt and one BuildKit, pinned alike
same_pins() {
  local one two
  one="$(helper_pins "$1")" && two="$(helper_pins "$2")" && [[ $one == "$two" ]] &&
    [[ $(grep -Ec ':[^@]+@sha256:[0-9a-f]{64}$' <<<"$one") == 2 && $(wc -l <<<"$one") -eq 2 ]]
}
publish="$workflows/publish-hardened-images.yaml"
rehearsal="$workflows/lint-test.yaml"
if ! same_pins "$publish" "$rehearsal"; then
  echo "FAIL the binfmt and BuildKit pins differ between $publish and $rehearsal:"
  diff <(helper_pins "$publish") <(helper_pins "$rehearsal") || true
  failures=$((failures + 1))
fi
# and the comparison sees a pin that is moved, left out or not pinned in one of them
for edit in 's|\(moby/buildkit:v[0-9.]*\)@sha256:.|\1@sha256:0|' '/tonistiigi\/binfmt:/d' \
  's|\(tonistiigi/binfmt:[^@]*\)@sha256:[0-9a-f]*|\1|'; do
  sed "$edit" "$rehearsal" >"$tmp/edited.yaml"
  if cmp -s "$rehearsal" "$tmp/edited.yaml" || same_pins "$publish" "$tmp/edited.yaml"; then
    echo "FAIL the helper image pins still compare equal after: $edit"
    failures=$((failures + 1))
  fi
done

if ((failures)); then
  echo "test-check-hardened-images: ${failures} failed"
  exit 1
fi
echo "test-check-hardened-images: all passed"
