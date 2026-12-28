#!/usr/bin/env bash
# Run a hardened image as the charts do and check it: as 10001:10001, with a read-only root, a
# writable /tmp alone, no capabilities and no-new-privileges. It reads what the image holds too: no
# shell, package manager or setuid file; the user 10001; an apk database that names the packages the
# image needs; licence texts and the package list that are not empty; CA roots; and binaries of the
# image's platform. In mcp-atlassian, Python must load the CA roots and a time zone and no binary may
# link to a missing library; in helm-test-node, Node.js must have its built-in roots.
#   mcp-atlassian   serves the chart's settings and lists the same tools as the upstream image that
#                   its Dockerfile names, with dummy credentials.
#   helm-test-node  runs the charts' helm test script against a mock server.
# With PLATFORM, the image must be of that platform, and each container made from it asks for it. A
# platform that the Docker server does not have runs under emulation, with longer waits and more
# memory for Node.js. The upstream image in the tools comparison runs on the server's own platform.
# Removes the containers it made. Needs docker and node.
# Usage: scripts/test-hardened-image.sh <mcp-atlassian|helm-test-node> <image reference> [PLATFORM]
set -euo pipefail

fail() {
  echo "test-hardened-image: $*" >&2
  exit 1
}

usage='usage: test-hardened-image.sh <mcp-atlassian|helm-test-node> <image reference> [linux/amd64|linux/arm64]'
(($# == 2 || $# == 3)) && [[ -n $2 && $2 != -* ]] || fail "$usage"
(($# == 2)) || [[ $3 == linux/amd64 || $3 == linux/arm64 ]] || fail "$usage"
name="$1"
image="$2"
platform="${3:-}"
[[ $name == mcp-atlassian || $name == helm-test-node ]] || fail "no checks for an image named $name"
for tool in docker node; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool not found"
done
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
check="$root/charts/mcp-server/files/mcp-check.js"

work="$(mktemp -d "${TMPDIR:-/tmp}/test-hardened-image.XXXXXX")"
containers=()
cleanup() {
  ((${#containers[@]} == 0)) || docker rm --force --volumes "${containers[@]}" >/dev/null 2>&1 ||
    echo "test-hardened-image: could not remove ${containers[*]}" >&2
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

harden=(--user 10001:10001 --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges)

# create ARG...: docker create, keeping the container in $container and in the list to remove
create() {
  container="$(docker create "$@")" || fail "docker create failed: $*"
  containers+=("$container")
}
start() { docker start "$container" >/dev/null || fail "the container of $1 did not start"; }
broken() { # MESSAGE: with the log of $container
  docker logs "$container" 2>&1 | tail -n 40 >&2 || true
  fail "$1"
}
running() { [[ $(docker inspect --format '{{.State.Running}}' "$container") == true ]]; }

# The platform of the image, and of the Docker server that runs it.
docker image inspect "$image" >/dev/null 2>&1 ||
  docker pull --quiet ${platform:+--platform "$platform"} "$image" >/dev/null ||
  fail "cannot pull $image"
actual="$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image")" || fail "cannot inspect $image"
[[ -z $platform || $actual == "$platform" ]] || fail "$image is $actual, not $platform"
platform="$actual"
case "$platform" in
  linux/amd64) python_arch=x86_64 node_arch=x64 ;;
  linux/arm64) python_arch=aarch64 node_arch=arm64 ;;
  *) fail "$image is $platform, not linux/amd64 or linux/arm64" ;;
esac
server_platform="$(docker version --format '{{.Server.Os}}/{{.Server.Arch}}')" || fail 'cannot reach Docker'
if [[ $platform == "$server_platform" ]]; then
  healthz_wait=120 mock_wait=30 memory=128m # the memory limit of the chart's helm test pod
else
  healthz_wait=600 mock_wait=180 memory=512m
  echo "test-hardened-image: $platform runs under emulation on $server_platform" >&2
fi
on=(--platform "$platform")

# What the image holds, read from a container that is never started.
create "${on[@]}" "$image"
user="$(docker inspect --format '{{.Config.User}}' "$container")"
[[ $user == 10001:10001 ]] || fail "$image runs as '$user', not 10001:10001"
docker export "$container" >"$work/rootfs.tar" || fail "cannot export the files of $image"
tar -tf "$work/rootfs.tar" >"$work/files" || fail "cannot list the files of $image"
LC_ALL=C tar -tvf "$work/rootfs.tar" >"$work/listing" || fail "cannot list the files of $image"
content() { tar -xOf "$work/rootfs.tar" "$1"; }                # FILE: what it holds; a link holds nothing
filled() { grep -Fxq -- "$1" "$work/files" && (($(content "$1" | wc -c) > 0)); } # FILE

forbidden="$(grep -E '(^|/)s?bin/(sh|ash|bash|csh|dash|fish|ksh|mksh|tcsh|zsh|apk|pip[0-9.]*|npm|npx|corepack|uv|uvx|yarn)(\.static)?$|(^|/)(busybox|toybox)(\.static)?$|(^|/)(site-packages|node_modules)/(pip|npm)/' \
  "$work/files" | head -n 5 || true)"
[[ -z $forbidden ]] || fail "$image has a shell or a package manager: $forbidden"
privileged="$(grep -E '^[-h]..[sS]|^[-h].{5}[sS]' "$work/listing" | head -n 5 || true)"
[[ -z $privileged ]] || fail "$image has a setuid or setgid file: $privileged"
users=0
! filled etc/passwd || users="$(content etc/passwd | grep -c '^[^:]*:[^:]*:10001:' || true)"
((users > 0)) || fail "$image has no user 10001 in /etc/passwd"

db="$(grep -Ex '(usr/)?lib/apk/db/installed' "$work/files" | head -n 1 || true)"
[[ -n $db ]] || fail "$image has no apk database"
content "$db" >"$work/installed"
awk -F: '$1 == "P" { print $2 }' "$work/installed" >"$work/packages"
[[ -s $work/packages ]] || fail "the apk database of $image lists no package"
required=(alpine-release musl ca-certificates-bundle)
if [[ $name == mcp-atlassian ]]; then
  required+=(tzdata libcrypto3 libssl3 libffi sqlite-libs zlib)
else
  required+=(libgcc libstdc++ libatomic)
fi
for package in "${required[@]}"; do
  grep -Fxq -- "$package" "$work/packages" || fail "the apk database of $image does not name $package"
done
if [[ $name == mcp-atlassian ]]; then
  gpl3="$(grep -E '^(readline|gdbm)' "$work/packages" || true)"
  [[ -z $gpl3 ]] || fail "$image must not have readline or gdbm, which are GPL-3.0: $gpl3"
fi

list=usr/share/licenses/alpine-packages.txt
filled "$list" || fail "$image has no /$list, or an empty one"
content "$list" >"$work/alpine-packages"
unlisted="$(awk -F '\t' 'NR == FNR { listed[$1] = 1; next } !($1 in listed)' \
  "$work/alpine-packages" "$work/packages" | head -n 5)"
[[ -z $unlisted ]] || fail "/$list of $image does not list: $unlisted"
gpl="$(sed -n 's/^L://p' "$work/installed" | tr '() ' '[\n*]' | grep -E '^(A|L)?GPL-' | sort -u || true)"
for id in $gpl; do
  filled "usr/share/licenses/spdx/$id.txt" || fail "$image has no text of $id, which one of its packages names"
done
licence() { # PATTERN WHAT
  local path
  path="$(grep -Ex "$1" "$work/files" | head -n 1 || true)"
  [[ -n $path ]] || fail "$image has no $2"
  filled "$path" || fail "$image has an empty $2"
}
if [[ $name == mcp-atlassian ]]; then
  licence 'app/\.venv/lib/python[0-9.]+/site-packages/mcp_atlassian-[^/]+\.dist-info/licenses/LICENSE' \
    'licence of mcp-atlassian'
  licence 'usr/local/lib/python[0-9.]+/LICENSE\.txt' 'licence of Python'
else
  licence 'usr/local/LICENSE' 'licence of Node.js'
fi
bundle=etc/ssl/certs/ca-certificates.crt
certificates=0
! filled "$bundle" || certificates="$(content "$bundle" | grep -c 'BEGIN CERTIFICATE' || true)"
((certificates >= 100)) || fail "$image has $certificates CA certificates in /$bundle, want at least 100"
echo "OK: $platform, 10001:10001, no shell, package manager or setuid file; the apk database, licences and CA bundle are there"

# What only the runtime in the image can tell. musl's loader lists what each binary links to; a
# library in a *.libs folder of a wheel finds its neighbours there, as when its module loads it.
python_check='
import glob, os, ssl, subprocess, sys, zoneinfo

arch = sys.implementation._multiarch.split("-")[0]
if arch != sys.argv[1]:
    sys.exit(f"its Python is built for {arch}, not {sys.argv[1]}")
roots = len(ssl.create_default_context().get_ca_certs())
if roots < 100:
    sys.exit(f"Python loads {roots} CA roots, want at least 100")
sys.modules["tzdata"] = None  # the system database, not a package of that name
try:
    zoneinfo.ZoneInfo("Europe/London")
except Exception as err:
    sys.exit(f"Python cannot load the time zone Europe/London: {err}")
loader = glob.glob("/lib/ld-musl-*.so.1")[0]
linked = 0
for folder, folders, files in os.walk("/"):
    if folder == "/":
        folders[:] = [d for d in folders if d not in ("dev", "proc", "sys")]
    for path in (os.path.join(folder, name) for name in files):
        if os.path.islink(path) or not os.path.isfile(path):
            continue
        with open(path, "rb") as binary:
            if binary.read(4) != b"\x7fELF":
                continue
        env = {"LD_LIBRARY_PATH": folder} if folder.endswith(".libs") else {}
        out = subprocess.run([loader, "--list", path], capture_output=True, text=True, env=env)
        missing = [line for line in out.stderr.splitlines() if "Error loading shared library" in line]
        if missing:
            sys.exit(f"{path} links to a missing library: {missing[0]}")
        linked += bool(out.stdout)
if linked < 20:
    sys.exit(f"the loader listed only {linked} binaries")
print(f"{roots} CA roots, a named time zone, and {linked} binaries with every library there")
'
# shellcheck disable=SC2016 # the backticks and ${...} are JavaScript
node_check='
const roots = require("node:tls").rootCertificates.length;
const fail = (message) => {
  console.error(message);
  process.exit(1);
};
if (process.arch !== process.argv[1]) fail(`its Node.js is built for ${process.arch}, not ${process.argv[1]}`);
if (roots < 100) fail(`Node.js has ${roots} built-in CA roots, want at least 100`);
console.log(`${roots} built-in CA roots`);
'
# inside ENTRYPOINT ARG...: run it in the image, without a network
inside() {
  local entrypoint="$1" output
  shift
  create "${harden[@]}" "${on[@]}" --network none --entrypoint "$entrypoint" "$image" "$@"
  output="$(docker start --attach "$container" 2>&1)" || fail "in $image: $output"
  echo "OK: $output"
}
if [[ $name == mcp-atlassian ]]; then
  inside python -c "$python_check" "$python_arch"
else
  inside node -e "$node_check" "$node_arch"
fi

# mcp-atlassian

# serve PLATFORM IMAGE ARG...: start IMAGE as the atlassian-mcp chart does, and wait for /healthz at $url
serve() {
  local of="$1" server="$2" port deadline
  shift 2
  create "${harden[@]}" --platform "$of" --publish 127.0.0.1::8000 "$@" "$server" --transport streamable-http
  start "$server"
  port="$(docker port "$container" 8000/tcp)" || broken "$server stopped at once"
  port="${port%%$'\n'*}"
  url="http://127.0.0.1:${port##*:}"
  deadline=$((SECONDS + healthz_wait))
  until node -e 'fetch(process.argv[1], { signal: AbortSignal.timeout(5000) })
    .then((res) => process.exit(res.status === 200 ? 0 : 1), () => process.exit(1))' "$url/healthz"; do
    running || broken "$server stopped before it answered /healthz"
    ((SECONDS < deadline)) || broken "$server did not answer /healthz within $healthz_wait s"
    sleep 1
  done
  echo "OK: $server answers /healthz"
}
mcp_check() { # EXPECT
  MCP_URL="$url/mcp" MCP_EXPECT="$1" node "$check" || broken "mcp-check.js failed, expecting $1"
}

test_mcp_atlassian() {
  # charts/atlassian-mcp/values.yaml, with the URLs of its ci/install-values.yaml
  local chart=(
    --env READ_ONLY_MODE=true --env HOME=/tmp --env MCP_ATLASSIAN_FILES_DIR=/tmp/files
    --env FASTMCP_HOME=/tmp/fastmcp --env FASTMCP_CHECK_FOR_UPDATES=off
    --env JIRA_URL=https://jira.example.com --env CONFLUENCE_URL=https://confluence.example.com
    --env MCP_ALLOWED_URL_DOMAINS=example.com
  )
  # ci/shared-credentials-values.yaml: one account for all requests, with dummy tokens
  local shared=(
    --env ALLOW_GLOBAL_CRED_FALLBACK=true --env JIRA_PERSONAL_TOKEN=dummy
    --env CONFLUENCE_PERSONAL_TOKEN=dummy
  )
  local upstream
  upstream="$(awk 'toupper($1) == "FROM" { for (i = 2; i <= NF; i++) if ($i !~ /^--/) { print $i; exit } }' \
    "$root/images/mcp-atlassian/Dockerfile")"
  [[ $upstream == *@sha256:* ]] || fail 'images/mcp-atlassian/Dockerfile names no pinned upstream image'

  serve "$platform" "$image" "${chart[@]}"
  mcp_check unauthorized
  serve "$platform" "$image" "${chart[@]}" "${shared[@]}"
  mcp_check tools
  node "$root/scripts/tests/print-mcp-tools.js" "$url/mcp" >"$work/tools.json" || broken 'cannot list the tools'
  serve "$server_platform" "$upstream" "${chart[@]}" "${shared[@]}"
  node "$root/scripts/tests/print-mcp-tools.js" "$url/mcp" >"$work/upstream.json" ||
    broken "cannot list the tools of $upstream"
  if ! cmp -s "$work/upstream.json" "$work/tools.json"; then
    diff "$work/upstream.json" "$work/tools.json" | head -n 40 >&2 || true
    fail "the tools/list of $image is not that of $upstream"
  fi
  echo "OK: the tools/list is identical to upstream's: $(grep -c '^  {' "$work/tools.json") tools"
}

# helm-test-node

# check_in STATUS OUTPUT NETWORK EXPECT URL: run mcp-check.js inside the image, as the helm test pod does
check_in() {
  local status=0 output
  create "${harden[@]}" "${on[@]}" --network "$3" --memory "$memory" --env "MCP_EXPECT=$4" --env "MCP_URL=$5" \
    --entrypoint node "$image" -e "$(<"$check")"
  output="$(docker start --attach "$container" 2>&1)" || status=$?
  # named by the status wanted: one check must print FAIL
  printf 'mcp-check.js, to exit %s: %s\n' "$1" "$output"
  [[ $status == "$1" && $output == *"$2"* ]] ||
    fail "mcp-check.js in $image: want exit $1 with '$2', got exit $status"
}

test_helm_test_node() {
  local server port="" deadline
  # the mock listens on 127.0.0.1, so each check joins its container's network
  create "${harden[@]}" "${on[@]}" --network none --entrypoint node "$image" \
    -e "$(<"$root/scripts/tests/mock-mcp-server.js")"
  server="$container"
  start 'the mock server'
  deadline=$((SECONDS + mock_wait))
  until [[ $port =~ ^[0-9]+$ ]]; do
    running || broken 'the mock server stopped'
    ((SECONDS < deadline)) || broken "the mock server printed no port within $mock_wait s"
    sleep 0.2
    port="$(docker logs "$server" 2>/dev/null)"
  done
  check_in 0 'listed 1 tool(s)' "container:$server" tools "http://127.0.0.1:$port/json"
  check_in 0 'answered 401' "container:$server" unauthorized "http://127.0.0.1:$port/unauthorized"
  # fetch refuses ports such as 9 by itself, so an ordinary one
  check_in 1 'ECONNREFUSED' none tools http://127.0.0.1:8000/mcp
  echo 'OK: mcp-check.js passes against the mock server and fails when nothing listens'
}

"test_${name//-/_}"
echo "test-hardened-image: $name passed"
