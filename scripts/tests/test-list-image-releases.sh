#!/usr/bin/env bash
# Tests for scripts/list-image-releases.sh, with a stub curl, and for the step of the Chart image updates
# workflow that runs it for every image (needs jq and ruby). No network.
# LISTER=/path runs them against another copy.
# shellcheck disable=SC2016,SC2034 # the stub body is literal; setups and checks are eval'd and read the variables
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
lister="${LISTER:-$root/scripts/list-image-releases.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/test-list-image-releases.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# The stub answers from routes/, keyed by method and URL; anything else is a 404. With a file "challenge", a
# registry request without a token is a 401 that carries it. It knows only the options the script may use,
# so a redirect-following -L fails.
mkdir "$tmp/bin"
cat >"$tmp/bin/curl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[[ $1 == -q ]] || { echo 'curl: -q must come first' >&2; exit 2; }
shift
headers='' out='' method=GET url='' auth='' accept='' proto=''
while (($#)); do
  case $1 in
    -sS | --globoff) ;;
    --proto) proto=$2; shift ;;
    --max-time | --retry | -w) shift ;;
    -D) headers=$2; shift ;;
    -o) out=$2; shift ;;
    --head) method=HEAD ;;
    -H)
      case $2 in
        'Authorization: Bearer '*) auth="${2#*Bearer }" ;;
        'Accept: '*) accept=$2 ;;
        *) echo "curl: header $2" >&2; exit 2 ;;
      esac
      shift
      ;;
    https://*) url=$1 ;;
    *) echo "curl: argument $1" >&2; exit 2 ;;
  esac
  shift
done
[[ $proto == '=https' && -n $url ]] || { echo 'curl: no https' >&2; exit 2; }
printf '%s %s%s\n' "$method" "$url" "${auth:+ auth=$auth}" >>calls
[[ -z ${FAIL_CURL:-} || $url != *"$FAIL_CURL"* ]] || exit 6
[[ $method != HEAD || $accept == *application/vnd.oci.image.index.v1+json* ]] || exit 2
key="routes/$(printf '%s %s' "$method" "$url" | cksum | tr ' ' _)"
if [[ -f challenge && $url == https://*/v2/* && -z $auth ]]; then
  printf 'HTTP/2 401\r\nWWW-Authenticate: %s\r\n\r\n' "$(<challenge)" >"$headers"
  : >"$out"
  printf 401
elif [[ -f $key.status ]]; then
  cp "$key.headers" "$headers"
  cp "$key.body" "$out"
  cat "$key.status"
else
  printf 'HTTP/2 404\r\n\r\n' >"$headers"
  : >"$out"
  printf 404
fi
STUB
chmod +x "$tmp/bin/curl"

# route METHOD URL STATUS BODY [HEADER...]
route() {
  local key header
  key="routes/$(printf '%s %s' "$1" "$2" | cksum | tr ' ' _)"
  printf '%s' "$3" >"$key.status"
  printf '%s' "$4" >"$key.body"
  printf 'HTTP/2 %s\r\n' "$3" >"$key.headers"
  shift 4
  for header in "$@"; do printf '%s\r\n' "$header" >>"$key.headers"; done
}

list='https://ghcr.io/v2/o/i/tags/list?n=1000'
# tags TAG...: a page body
tags() { jq -cn '{name: "o/i", tags: $ARGS.positional}' --args "$@"; }
# page URL BODY [HEADER...]
page() {
  local url="$1" body="$2"
  shift 2
  route GET "$url" 200 "$body" "$@"
}
sha() { printf 'sha256:'; printf "%064d" 0 | tr 0 "$1"; }
# digest TAG CHAR [BASE]: the digest the registry serves for a tag
digest() {
  route HEAD "${3:-https://ghcr.io/v2/o/i}/manifests/$1" 200 '' "Docker-Content-Digest: $(sha "$2")"
}
# login REALM SERVICE: the registry wants a token from REALM, which gives tok.en
login() {
  printf 'Bearer realm="%s",service="%s",scope="repository:o/i:pull"' "$1" "$2" >challenge
  route GET "$1?service=$2&scope=repository:o/i:pull" 200 '{"token":"tok.en"}'
}

# row STATUS WANT_ERR WANT_OUT SETUP [ARG...]: run SETUP in an empty registry, then the script with ARG
# (default: ghcr.io/o/i:v1.2.0); expect STATUS, WANT_ERR in stderr and exactly WANT_OUT on stdout
row() {
  local status="$1" want="$2" out="$3" setup="$4" got=0 made err
  shift 4
  (($#)) || set -- ghcr.io/o/i:v1.2.0
  cd "$tmp"
  rm -rf work
  mkdir -p work/routes
  cd work
  : >calls
  export FAIL_CURL=''
  eval "$setup"
  made="$(PATH="$tmp/bin:$PATH" "$BASH" "$lister" "$@" 2>"$tmp/err")" || got=$?
  err="$(<"$tmp/err")"
  if [[ $got != "$status" || $err != *"$want"* || $made != "$out" ]]; then
    echo "FAIL ${setup} $*: want ${status} '${want}' out '${out}'; got ${got}: stderr '${err}' out '${made}'"
    failures=$((failures + 1))
  fi
}
check() {
  if ! eval "$2"; then
    echo "FAIL $1: $2"
    failures=$((failures + 1))
  fi
}

nl=$'\n'

# nothing newer, and no digest is asked for
row 0 '' '' 'page "$list" "$(tags v1.0.0 v1.2.0 latest)"'
check 'no HEAD' '! grep -q ^HEAD calls'
# newer ones, oldest first by number, whatever the list's order; older ones stay out
row 0 '' "v1.2.1 $(sha a)${nl}v1.9.0 $(sha b)${nl}v1.10.0 $(sha c)${nl}v2.0.0 $(sha d)" \
  'page "$list" "$(tags v2.0.0 v1.10.0 v1.2.0 v1.9.0 v1.2.1 v1.1.9 v0.9.0)"
   digest v1.2.1 a; digest v1.9.0 b; digest v1.10.0 c; digest v2.0.0 d'
# only the pin's own shape
row 0 '' "v1.3.0 $(sha a)" 'page "$list" "$(tags v1.2.0 v1.3.0 1.4.0 v1.4 v1 v1.4.0-rc.1 v1.4.0-debian \
  v1.04.0 sha-d0fac60 latest sha256-abc.sig xv1.4.0 v1.4.0x)"; digest v1.3.0 a'
row 0 '' "4.6.0-uvx $(sha a)" 'page "$list" "$(tags 4.5.0-uvx 4.6.0-uvx 4.7.0 4.7.0-deno 4.7.0-uvx-debian \
  4.7.0-rc.1-uvx v4.7.0-uvx uvx)"; digest 4.6.0-uvx a' ghcr.io/o/i:4.5.0-uvx
row 0 '' "1.3.0 $(sha a)" 'page "$list" "$(tags 1.2.0 1.3.0 v1.4.0 1.4.0-uvx)"; digest 1.3.0 a' ghcr.io/o/i:1.2.0

# A dated pin: each higher version once, at its earliest date, whatever the list's order; no later date of
# the pinned version, no lower version and no tag without a date. Only the digests of those are asked for.
dated=ghcr.io/o/i:3.6.0-2026-12-28
row 0 '' "3.6.1-2026-12-30 $(sha a)${nl}3.10.0-2027-01-31 $(sha b)" 'page "$list" "$(tags 3.10.0-2027-02-02 \
  3.6.1-2027-01-01 3.6.0-2026-12-28 3.6.0-2026-12-29 3.6.0-2027-01-05 3.5.0-2027-01-05 3.10.0-2027-01-31 \
  3.6.1-2026-12-30 3.10.0-2027-02-01 3.6.1-2026-12-31 3.7.0 3.8.0-uvx v3.9.0-2027-01-01 latest 3.6.0)"
  digest 3.6.1-2026-12-30 a; digest 3.10.0-2027-01-31 b' "$dated"
check 'one digest for each version' '[[ $(grep -c ^HEAD calls) -eq 2 ]]'
# the earliest date across pages
row 0 '' "3.7.0-2027-01-01 $(sha a)" 'page "$list" "$(tags 3.6.0-2026-12-28 3.7.0-2027-01-02)" \
  "link: </v2/o/i/tags/list?last=x>; rel=\"next\""
  page "https://ghcr.io/v2/o/i/tags/list?last=x" "$(tags 3.7.0-2027-01-01)"; digest 3.7.0-2027-01-01 a' "$dated"
# a later date of the pinned version is no release, and neither is an earlier one
row 0 '' '' 'page "$list" "$(tags 3.6.0-2026-12-27 3.6.0-2026-12-28 3.6.0-2026-12-29 3.6.0-2027-01-01)"' "$dated"
check 'no HEAD' '! grep -q ^HEAD calls'
# the ends of the months and days
row 0 '' "3.7.0-2027-01-01 $(sha a)${nl}3.8.0-2027-12-31 $(sha b)" 'page "$list" \
  "$(tags 3.6.0-2026-12-28 3.7.0-2027-01-01 3.8.0-2027-12-31)"; digest 3.7.0-2027-01-01 a
  digest 3.8.0-2027-12-31 b' "$dated"
# a date of another shape is no date: the newest version has only such, and none is the earliest of another
row 0 '' "3.7.0-2027-01-09 $(sha a)" 'page "$list" "$(tags 3.6.0-2026-12-28 3.7.0-2027-00-01 3.7.0-2027-01-00 \
  3.7.0-2027-01-09 3.8.0-20270101 3.8.0-2027-13-01 3.8.0-2027-00-10 3.8.0-2027-01-32 3.8.0-2027-01-00 \
  3.8.0-2027-1-05 3.8.0-27-01-05 3.8.0-2027-01-05-r1 3.8.0-2027-01-05-uvx 3.8.0-2027-01-05.1 3.8.0-r1 3.8.0)"
  digest 3.7.0-2027-01-09 a' "$dated"
# with a leading v, only dated tags that have it
row 0 '' "v3.7.0-2027-01-02 $(sha a)" 'page "$list" "$(tags v3.6.0-2026-12-28 v3.7.0-2027-01-02 3.8.0-2027-01-01)"
  digest v3.7.0-2027-01-02 a' ghcr.io/o/i:v3.6.0-2026-12-28
# a pin without a date never lists a dated tag
row 0 '' '' 'page "$list" "$(tags v1.2.0 v1.3.0-2026-12-28)"'
row 0 '' '' 'page "$list" "$(tags 4.5.0-uvx 4.6.0-2026-12-28 4.6.0-uvx-2026-12-28 4.6.0-2026-12-28-uvx)"' \
  ghcr.io/o/i:4.5.0-uvx
# the pinned date itself must be listed
row 1 'does not have the pinned tag' '' 'page "$list" "$(tags 3.6.0-2026-12-29 3.6.0)"' "$dated"

# A rebuilt pin, -r<N>: each X.Y.Z once, at its highest N as a number, whatever the list's order. A higher
# N of the pinned version is a release; a lower one, the pinned one and a lower version are not.
rebuilt=ghcr.io/o/i:0.25.2-r1
# nothing but the pin, and no digest is asked for
row 0 '' '' 'page "$list" "$(tags 0.25.2-r1 0.25.1-r9 0.25.1-r10 0.24.9-r20)"' "$rebuilt"
check 'no HEAD' '! grep -q ^HEAD calls'
# a rebuild of the pinned version; r10 is after r9
row 0 '' "0.25.2-r10 $(sha a)" 'page "$list" "$(tags 0.25.2-r10 0.25.2-r1 0.25.2-r9 0.25.2-r2)"
  digest 0.25.2-r10 a' "$rebuilt"
check 'one digest for each version' '[[ $(grep -c ^HEAD calls) -eq 1 ]]'
# the pinned rebuild in the middle: only a higher one counts
row 0 '' '' 'page "$list" "$(tags 0.25.2-r2 0.25.2-r9 0.25.2-r10)"' ghcr.io/o/i:0.25.2-r10
row 0 '' "0.25.2-r10 $(sha a)" 'page "$list" "$(tags 0.25.2-r9 0.25.2-r10 0.25.2-r8)"; digest 0.25.2-r10 a' \
  ghcr.io/o/i:0.25.2-r9
# a new version and a rebuild together, and two rebuilds of one new version: oldest first, one of each
row 0 '' "0.25.2-r2 $(sha a)${nl}0.25.3-r2 $(sha b)${nl}0.26.0-r1 $(sha c)${nl}1.0.0-r10 $(sha d)" \
  'page "$list" "$(tags 1.0.0-r9 0.25.3-r2 0.26.0-r1 0.25.2-r2 0.25.3-r1 1.0.0-r10 0.25.2-r1 0.25.1-r7)"
   digest 0.25.2-r2 a; digest 0.25.3-r2 b; digest 0.26.0-r1 c; digest 1.0.0-r10 d' "$rebuilt"
check 'one digest for each version' '[[ $(grep -c ^HEAD calls) -eq 4 ]]'
# the highest across pages
row 0 '' "0.25.3-r3 $(sha a)" 'page "$list" "$(tags 0.25.2-r1 0.25.3-r3)" \
  "link: </v2/o/i/tags/list?last=x>; rel=\"next\""
  page "https://ghcr.io/v2/o/i/tags/list?last=x" "$(tags 0.25.3-r2)"; digest 0.25.3-r3 a' "$rebuilt"
# a rebuilt pin follows no other shape: not the bare version, another suffix, -r alone, -r0, -r01, -rc1, a
# date, a suffix after the number or another leading v
row 0 '' '' 'page "$list" "$(tags 0.25.2-r1 0.25.2 0.25.3 0.26.0 1.0.0 0.25.3-r 0.25.3-r0 0.25.2-r02 0.25.3-r01 \
  0.25.3-rc1 0.25.3-uvx 0.25.3-2026-12-28 0.25.3-r2-uvx 0.25.3-uvx-r2 0.25.3-r2.1 0.25.3.1-r2 0.25-r2 v0.25.3-r2 \
  0.25.3-R2 0.25.3r2)"' "$rebuilt"
check 'no HEAD' '! grep -q ^HEAD calls'
# nor does a pin of another shape follow a rebuild: none, letters, -r alone among them, or a date
row 0 '' '' 'page "$list" "$(tags 0.25.2 0.25.2-r2 0.25.3-r1)"' ghcr.io/o/i:0.25.2
row 0 '' '' 'page "$list" "$(tags 4.5.0-uvx 4.5.0-r2 4.6.0-r1 4.6.0-uvx-r1)"' ghcr.io/o/i:4.5.0-uvx
row 0 '' "1.3.0-r $(sha a)" 'page "$list" "$(tags 1.2.0-r 1.2.0-r1 1.3.0-r 1.3.0-r2 1.4.0-r1)"; digest 1.3.0-r a' \
  ghcr.io/o/i:1.2.0-r
row 0 '' '' 'page "$list" "$(tags 3.6.0-2026-12-28 3.6.0-r1 3.7.0-r1)"' "$dated"
# with a leading v, only rebuilds that have it
row 0 '' "v1.2.0-r2 $(sha a)" 'page "$list" "$(tags v1.2.0-r1 v1.2.0-r2 1.3.0-r1)"; digest v1.2.0-r2 a' \
  ghcr.io/o/i:v1.2.0-r1
# the pinned rebuild itself must be listed
row 1 'does not have the pinned tag' '' 'page "$list" "$(tags 0.25.2-r2 0.25.2)"' "$rebuilt"

# the second page is followed, by a relative link or one to the same host
for link in '</v2/o/i/tags/list?last=v1.2.0&n=1000>; rel="next"' \
  '<https://ghcr.io/v2/o/i/tags/list?last=v1.2.0&n=1000>; rel=next'; do
  row 0 '' "v1.3.0 $(sha a)" "page \"\$list\" \"\$(tags v1.2.0)\" 'Link: $link'
    page 'https://ghcr.io/v2/o/i/tags/list?last=v1.2.0&n=1000' \"\$(tags v1.3.0)\"; digest v1.3.0 a"
done
# the pin may be on the second page
row 0 '' '' 'page "$list" "$(tags v1.0.0)" "link: </v2/o/i/tags/list?last=x>; rel=\"next\""
  page "https://ghcr.io/v2/o/i/tags/list?last=x" "$(tags v1.2.0)"'
# and the second page must be what it should be
row 1 'HTTP 404' '' 'page "$list" "$(tags v1.2.0)" "link: </v2/o/i/tags/list?last=x>; rel=\"next\""'
row 1 'not a list of tags' '' 'page "$list" "$(tags v1.2.0)" "link: </v2/o/i/tags/list?last=x>; rel=\"next\""
  page "https://ghcr.io/v2/o/i/tags/list?last=x" "<html>"'

# a next page elsewhere is an error and is not asked for
for link in '<https://evil.example/v2/o/i/tags/list?last=x>' '<http://ghcr.io/v2/o/i/tags/list?last=x>' \
  '<//evil.example/v2/o/i/tags/list?last=x>' '<https://ghcr.io.evil.example/v2/o/i/tags/list?last=x>' \
  '<https://ghcr.io@evil.example/v2/o/i/tags/list?last=x>' '<v2/o/i/tags/list?last=x>' '</v2/o/other/tags/list?last=x>' \
  '</v2/o/i/tags/list?last=x y>'; do
  row 1 'is not on the registry' '' "page \"\$list\" \"\$(tags v1.2.0)\" 'link: $link; rel=\"next\"'"
  check "$link: one request" '[[ $(wc -l <calls) -eq 1 ]]'
done
for link in 'next please' '</v2/o/i/tags/list?last=x>; rel="prev"' \
  '</v2/o/i/tags/list?a=1>; rel="next", <https://evil.example/>; rel="next"'; do
  row 1 'cannot be read' '' "page \"\$list\" \"\$(tags v1.2.0)\" 'link: $link'"
done
row 1 'more than 100 pages' '' 'page "$list" "$(tags v1.2.0)" "link: </v2/o/i/tags/list?n=1000>; rel=\"next\""'

# the pin must be listed
row 1 'does not have the pinned tag' '' 'page "$list" "$(tags v1.3.0)"'
row 1 'does not have the pinned tag' '' 'page "$list" "$(tags)"'
row 1 'does not have the pinned tag' '' 'page "$list" "$(tags 1.2.0 v1.2.0-rc.1)"'
# a page that is not a list of tags
for body in '' '<html></html>' '[]' '{}' '{"tags":null}' '{"tags":"v1.2.0"}' '{"tags":[1]}' \
  '{"tags":["v1.2.0","a b"]}' '{"tags":["v1.2.0","v1.3.0\nx"]}' '{"tags":["v1.2.0"]}{"tags":[]}'; do
  row 1 'not a list of tags' '' "page \"\$list\" '$body'"
done
row 1 'HTTP 500' '' 'route GET "$list" 500 "$(tags v1.2.0)"'
row 1 'HTTP 404' '' ':'
row 1 'HTTP 301' '' 'route GET "$list" 301 "" "location: https://evil.example/"'
row 1 'cannot reach' '' 'FAIL_CURL=tags/list'

# a newer tag without a digest is an error, and nothing is printed, not even the tags that have one
two='page "$list" "$(tags v1.2.0 v1.3.0 v1.4.0)"; digest v1.3.0 a'
row 1 'no digest for v1.4.0: HTTP 404' '' "$two"
row 1 'no digest for v1.4.0' '' "$two; route HEAD https://ghcr.io/v2/o/i/manifests/v1.4.0 200 ''"
for bad in sha256:abc "sha512:$(printf '%064d' 0)" "$(sha A)" "$(sha a) x"; do
  row 1 'no digest for v1.4.0' '' "$two; route HEAD https://ghcr.io/v2/o/i/manifests/v1.4.0 200 '' \
    'docker-content-digest: $bad'"
done
row 1 'cannot reach' '' "$two; digest v1.4.0 b; FAIL_CURL=manifests/v1.4.0"

# a token is asked for once and sent to the registry only
row 0 '' "v1.3.0 $(sha a)" 'login https://ghcr.io/token ghcr.io; page "$list" "$(tags v1.2.0 v1.3.0)"; digest v1.3.0 a'
check 'the token is used' 'grep -qx "HEAD https://ghcr.io/v2/o/i/manifests/v1.3.0 auth=tok.en" calls'
check 'one token request' '[[ $(grep -c "/token" calls) -eq 1 ]]'
check 'no token to the token address' '! grep "/token.*auth=" calls'
# Docker Hub: another registry host, and its token host is known
hub=https://registry-1.docker.io/v2/o/i
row 0 '' "v1.3.0 $(sha a)" 'login https://auth.docker.io/token registry.docker.io
  page "$hub/tags/list?n=1000" "$(tags v1.2.0 v1.3.0)"; digest v1.3.0 a "$hub"' o/i:v1.2.0
row 0 '' '' 'page "https://registry-1.docker.io/v2/library/i/tags/list?n=1000" "$(tags v1.2.0)"' i:v1.2.0
# a token address on another host is not asked
for realm in https://evil.example/token https://ghcr.io.evil.example/token http://ghcr.io/token \
  https://auth.docker.io/token 'https://ghcr.io@evil.example/token' 'https://ghcr.io/token?to=x'; do
  row 1 'token address on another host' '' "login '$realm' ghcr.io"
  check "$realm: one request" '[[ $(wc -l <calls) -eq 1 ]]'
done
row 1 'token address on another host' '' 'login https://auth.docker.io.evil.example/token registry.docker.io' o/i:v1.2.0
row 1 'cannot do' '' 'echo "Basic realm=x" >challenge'
row 1 'no token service' '' 'echo "Bearer realm=\"https://ghcr.io/token\"" >challenge'
asked='login https://ghcr.io/token ghcr.io; token="https://ghcr.io/token?service=ghcr.io&scope=repository:o/i:pull"'
row 1 'the token request answered HTTP 403' '' "$asked; route GET \"\$token\" 403 '{}'"
for body in '{}' '' '{"token":""}' '{"token":5}' '{"token":"a b"}' '{"token":"a\nb"}'; do
  row 1 'gave no token' '' "$asked; route GET \"\$token\" 200 '$body'"
done
# a token the registry does not accept is not asked for again
row 1 'HTTP 401' '' "route GET \"\$list\" 401 '' 'www-authenticate: Bearer realm=\"https://ghcr.io/token\",service=\"ghcr.io\"'
  route GET 'https://ghcr.io/token?service=ghcr.io&scope=repository:o/i:pull' 200 '{\"token\":\"tok.en\"}'"
check 'the list is asked twice, the token once' '[[ $(wc -l <calls) -eq 3 ]]'

# arguments
for ref in '' ghcr.io/o/i 'ghcr.io/o/i:' ghcr.io/o/i:latest ghcr.io/o/i:1.2 ghcr.io/o/i:v1.2.0-rc.1 \
  ghcr.io/o/i:v01.2.0 'ghcr.io/o/i:v1.2.0 x'; do
  row 1 'list-image-releases:' '' ':' "$ref"
  check "$ref: no request" '[[ ! -s calls ]]'
done
for ref in ghcr.io/O/i:v1.2.0 ghcr.io/o/../i:v1.2.0 'ghcr.io/o/i?x=1:v1.2.0' 'ghcr_.io/o/i:v1.2.0' \
  ghcr.io:443/o/i:v1.2.0 '/o/i:v1.2.0'; do
  row 1 'list-image-releases:' '' ':' "$ref"
  check "$ref: no request" '[[ ! -s calls ]]'
done
row 1 'usage:' '' ':' ghcr.io/o/i:v1.2.0 extra
for tag in 3.6.0-2026-13-01 3.6.0-2026-00-01 3.6.0-2026-01-00 3.6.0-2026-01-32 3.6.0-20261228 3.6.0-2026-12 \
  3.6.0-26-12-28 3.6.0-2026-12-28-r1 3.6.0-2026-12-28-uvx 3.6.0-uvx-2026-12-28 3.6-2026-12-28 3.6.0-r0 \
  3.6.0-r01 3.6.0-rc1 3.6.0-r1.1 3.6.0-r1-uvx 3.6.0-uvx-r1 3.6.0-r1234567890; do
  row 1 'the tag is not [v]X.Y.Z, [v]X.Y.Z-<letters>, [v]X.Y.Z-r<N> or' '' ':' "ghcr.io/o/i:$tag"
  check "$tag: no request" '[[ ! -s calls ]]'
done

# The workflow's step: each image once, one that fails stops no other and fails the step.
workflow="$root/.github/workflows/chart-image-updates.yaml"
ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["jobs"]["list"]["steps"].find { |s| s["id"] == "releases" }["run"]' \
  "$workflow" >"$tmp/step.sh"
rm -rf "$tmp/step"
mkdir -p "$tmp/step/scripts"
cd "$tmp/step"
digest_of="@$(sha a)"
cat >scripts/list-chart-images.sh <<STUB
[[ -z \${FAIL_IMAGES:-} ]] || exit 1
printf '%s\n' 'a one o/a:1.0.0$digest_of' 'b two ghcr.io/o/b:v2.0.0$digest_of' \
  'a helm-test o/c:3.0.0$digest_of' 'b helm-test o/c:3.0.0$digest_of'
STUB
cat >scripts/list-image-releases.sh <<STUB
echo "\$1" >>listed
case \$1 in
  o/a:1.0.0) printf '1.1.0 $(sha b)\n1.2.0 $(sha c)\n' ;;
  o/c:3.0.0) ;;
  *) exit 1 ;;
esac
STUB
got=0
GITHUB_OUTPUT="$tmp/step/output" bash -e "$tmp/step.sh" >log 2>&1 || got=$?
check 'a failed image fails the step' '((got == 1))'
check 'it is named' 'grep -q "::error::cannot list the releases of ghcr.io/o/b" log'
check 'each image once' '[[ $(sort listed) == "ghcr.io/o/b:v2.0.0${nl}o/a:1.0.0${nl}o/c:3.0.0" ]]'
check 'the others are passed on' '[[ $(<output) == "releases<<END_OF_RELEASES
o/a 1.0.0 1.1.0 $(sha b)
o/a 1.0.0 1.2.0 $(sha c)
o/c 3.0.0 -
END_OF_RELEASES" ]]'
rm -f output
got=0
FAIL_IMAGES=1 GITHUB_OUTPUT="$tmp/step/output" bash -e "$tmp/step.sh" >log 2>&1 || got=$?
check 'no list of images fails the step' '((got != 0)) && [[ ! -s output ]]'

if ((failures)); then
  echo "test-list-image-releases: ${failures} failed"
  exit 1
fi
echo "test-list-image-releases: all passed"
