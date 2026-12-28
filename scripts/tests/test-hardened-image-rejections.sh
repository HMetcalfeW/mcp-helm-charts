#!/usr/bin/env bash
# Tests that scripts/test-hardened-image.sh rejects broken images. It builds helm-test-node and
# mcp-atlassian for this machine, derives from each build one image per break, and expects the test to
# fail with that break's message. A copy with no break, derived the same way, must pass.
# Builds with the Docker context's own builder, which sees local images, whichever builder is selected.
# Removes the images it made. Needs docker and node; make ci does not run it.
# Usage: scripts/tests/test-hardened-image-rejections.sh
# shellcheck disable=SC2016 # the breaks and JavaScript are literal
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
checker="$root/scripts/test-hardened-image.sh"
for tool in docker node; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "test-hardened-image-rejections: $tool not found" >&2
    exit 1
  }
done
builder="$(docker context show)"
prefix="hardened-image-rejections-$$"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/image-rejections.XXXXXX")"
made=()
cleanup() {
  local image
  for image in ${made[@]+"${made[@]}"}; do
    ! docker image inspect "$image" >/dev/null 2>&1 || docker image rm "$image" >/dev/null ||
      echo "test-hardened-image-rejections: could not remove $image" >&2
  done
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
failures=0
cases=0

build() { # TAG CONTEXT
  made+=("$1")
  docker buildx build --builder "$builder" --provenance=false --load --tag "$1" "$2" >"$tmp/build.log" 2>&1 || {
    cat "$tmp/build.log" >&2
    echo "test-hardened-image-rejections: cannot build $1" >&2
    exit 1
  }
}
for name in helm-test-node mcp-atlassian; do
  echo "building $name"
  build "$prefix/$name:good" "$root/images/$name"
done

# derive NAME BREAK [INSTRUCTION...]: $image becomes NAME's good image after BREAK, a shell command run
# in its root by the base of the Dockerfile's rootfs stage, with the settings of the Dockerfile's final
# stage and then INSTRUCTION. /broken.js is in that shell's working directory to copy from.
derive() {
  local name="$1" change="$2" dockerfile="$root/images/$1/Dockerfile" helper
  shift 2
  helper="$(awk '$1 == "FROM" && $NF == "rootfs" { print $2 }' "$dockerfile")"
  image="$prefix/$name:broken"
  {
    printf 'FROM %s AS good\nFROM %s AS work\n' "$prefix/$name:good" "$helper"
    printf 'COPY --from=good / /r/\nCOPY broken.js /broken.js\nRUN set -eu; cd /r; %s\n' "$change"
    printf 'FROM scratch\nCOPY --from=work /r/ /\n'
    sed -n '/^FROM scratch/,$p' "$dockerfile" | grep -E '^(ENV|WORKDIR|USER|ENTRYPOINT) '
    (($# == 0)) || printf '%s\n' "$@"
  } >"$tmp/context/Dockerfile"
  build "$image" "$tmp/context"
}

report() { # LABEL STATUS WANTED_STATUS MESSAGE
  cases=$((cases + 1))
  if [[ $2 == "$3" && $output == *"$4"* ]]; then
    echo "ok   $1"
  else
    echo "FAIL $1: want exit $3 with '$4', got exit $2"
    printf '%s\n' "$output" | tail -n 15
    failures=$((failures + 1))
  fi
}
# runs LABEL STATUS MESSAGE ARG...: run the image test with ARG
runs() {
  local label="$1" want="$2" message="$3" status=0
  shift 3
  output="$("$checker" "$@" 2>&1)" || status=$?
  report "$label" "$status" "$want" "$message"
}
# rejects NAME LABEL MESSAGE BREAK [INSTRUCTION...]
rejects() {
  local name="$1" label="$2" message="$3" change="$4"
  shift 4
  derive "$name" "$change" "$@"
  runs "$name: $label" 1 "$message" "$name" "$image"
  docker image rm "$image" >/dev/null
}

mkdir "$tmp/context"
# For the two checks that no file can break: Node.js loads this and lies about itself.
cat >"$tmp/context/broken.js" <<'JS'
const Module = require('node:module');
const load = Module.prototype.require;
if (process.env.BREAK === 'roots') {
  Module.prototype.require = function (id) {
    return id === 'node:tls' ? { rootCertificates: [] } : load.call(this, id);
  };
} else {
  Object.defineProperty(process, 'arch', { value: 'mips' });
}
JS

# the good case: the same derivation with nothing broken
derive helm-test-node :
runs 'helm-test-node: nothing broken' 0 'test-hardened-image: helm-test-node passed' helm-test-node "$image"
platform="$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image")"
runs 'helm-test-node: its own platform' 0 'test-hardened-image: helm-test-node passed' \
  helm-test-node "$image" "$platform"
other=linux/amd64
[[ $platform != "$other" ]] || other=linux/arm64
runs 'helm-test-node: another platform' 1 "is $platform, not $other" helm-test-node "$image" "$other"
runs 'helm-test-node: an unknown platform' 1 'usage:' helm-test-node "$image" linux/386
docker image rm "$image" >/dev/null

on_node() { rejects helm-test-node "$@"; }
on_node 'runs as root' "runs as '0:0', not 10001:10001" : 'USER 0:0'
on_node 'a shell, setuid' 'has a shell or a package manager: bin/sh' \
  'mkdir -p bin; : >bin/sh; chmod 4755 bin/sh'
for shell in ksh zsh mksh; do
  on_node "$shell" "has a shell or a package manager: usr/bin/$shell" "mkdir -p usr/bin; : >usr/bin/$shell"
done
on_node 'a static package manager' 'has a shell or a package manager: sbin/apk.static' \
  'mkdir -p sbin; : >sbin/apk.static'
on_node 'busybox outside bin' 'has a shell or a package manager: usr/lib/busybox' ': >usr/lib/busybox'
on_node 'toybox outside bin' 'has a shell or a package manager: tmp/toybox' ': >tmp/toybox'
on_node 'a setuid file' 'has a setuid or setgid file' ': >usr/local/bin/helper; chmod 4755 usr/local/bin/helper'
on_node 'a setgid file' 'has a setuid or setgid file' ': >usr/local/bin/helper; chmod 2755 usr/local/bin/helper'
on_node 'no /etc/passwd' 'has no user 10001 in /etc/passwd' 'rm etc/passwd'
on_node 'no user 10001' 'has no user 10001 in /etc/passwd' "sed -i '/:10001:/d' etc/passwd"
on_node 'no apk database' 'has no apk database' 'rm lib/apk/db/installed'
on_node 'an empty apk database' 'lists no package' ': >lib/apk/db/installed'
on_node 'a package not in the database' 'does not name libstdc++' \
  "sed -i 's/^P:libstdc++\$/P:other/' lib/apk/db/installed"
on_node 'no package list' 'or an empty one' 'rm usr/share/licenses/alpine-packages.txt'
on_node 'an empty package list' 'or an empty one' ': >usr/share/licenses/alpine-packages.txt'
on_node 'a package not in the list' 'does not list: musl' \
  "sed -i '/^musl[[:space:]]/d' usr/share/licenses/alpine-packages.txt"
on_node 'an empty GPL text' 'has no text of GPL-2.0-or-later' ': >usr/share/licenses/spdx/GPL-2.0-or-later.txt'
on_node 'no licence' 'has no licence of Node.js' 'rm usr/local/LICENSE'
on_node 'an empty licence' 'has an empty licence of Node.js' ': >usr/local/LICENSE'
on_node 'no CA certificates' 'has 0 CA certificates' 'rm etc/ssl/certs/ca-certificates.crt'
on_node 'no built-in CA roots' 'Node.js has 0 built-in CA roots' 'cp /broken.js .' \
  'ENV BREAK=roots NODE_OPTIONS=--require=/broken.js'
on_node 'a Node.js of another platform' 'its Node.js is built for mips' 'cp /broken.js .' \
  'ENV BREAK=arch NODE_OPTIONS=--require=/broken.js'

on_atlassian() { rejects mcp-atlassian "$@"; }
site='app/.venv/lib/python*/site-packages'
on_atlassian 'no licence of mcp-atlassian' 'has an empty licence of mcp-atlassian' \
  "for f in $site/mcp_atlassian-*.dist-info/licenses/LICENSE; do : >\$f; done"
on_atlassian 'an empty licence of Python' 'has an empty licence of Python' \
  'for f in usr/local/lib/python*/LICENSE.txt; do : >$f; done'
on_atlassian 'pip' 'has a shell or a package manager' "for d in $site; do mkdir \$d/pip; : >\$d/pip/__init__.py; done"
on_atlassian 'uv in the virtual environment' 'has a shell or a package manager: app/.venv/bin/uv' \
  ': >app/.venv/bin/uv'
on_atlassian 'readline in the database' 'must not have readline or gdbm' \
  "printf 'P:readline\nV:1\n\n' >>lib/apk/db/installed"
on_atlassian 'no time zones in the database' 'does not name tzdata' \
  "sed -i 's/^P:tzdata\$/P:other/' lib/apk/db/installed"
on_atlassian 'Python finds no CA roots' 'Python loads 0 CA roots' 'rm etc/ssl/cert.pem'
on_atlassian 'no named time zone' 'cannot load the time zone Europe/London' 'rm usr/share/zoneinfo/Europe/London'
on_atlassian 'a missing library' 'links to a missing library' 'rm usr/lib/libffi.so*'

if ((failures)); then
  echo "test-hardened-image-rejections: $failures of $cases failed"
  exit 1
fi
echo "test-hardened-image-rejections: all $cases passed"
