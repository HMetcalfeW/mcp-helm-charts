#!/usr/bin/env bash
# Print "<tag> <digest>" for each release of an image that is newer than TAG, oldest first, and nothing
# when there is none. A release has TAG's exact shape: the same leading "v" or none, three numbers and the
# same suffix or none. The suffix is lower-case letters, the number of a rebuild, -r<N> with N from 1, or
# the date of a build, -<yyyy-mm-dd>.
# A rebuild of any number has the shape of a rebuilt TAG. A higher N of the same three numbers is newer,
# and each X.Y.Z is printed once, with its highest N in the list: a rebuild replaces the one before it.
# A build of any date has the shape of a dated TAG; a later build of the same three numbers is not newer,
# and each newer X.Y.Z is printed once, with its earliest date in the list, so that its digest does not
# change while new builds appear.
# Asks the registry's OCI distribution API, with an anonymous token when it wants one.
# Fails, printing nothing, on anything it cannot be sure of: no list, a list without TAG, a page that is
# not a list of tags, a next page or token address on another host or a newer tag without a digest.
# Usage: scripts/list-image-releases.sh <repository>:<tag>
# Needs curl and jq.
set -euo pipefail

fail() {
  echo "list-image-releases: $*" >&2
  exit 1
}

(($# == 1)) && [[ $1 == *:* ]] || fail 'usage: list-image-releases.sh <repository>:<tag>'
repository="${1%:*}"
pin="${1##*:}"
number='(0|[1-9][0-9]{0,8})'
rebuild_re='-r[1-9][0-9]{0,8}'
date_re='[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])'
[[ $pin =~ ^(v?)$number\.$number\.$number(-[a-z]+|$rebuild_re|-$date_re)?$ ]] ||
  fail 'the tag is not [v]X.Y.Z, [v]X.Y.Z-<letters>, [v]X.Y.Z-r<N> or [v]X.Y.Z-<yyyy-mm-dd>'
prefix="${BASH_REMATCH[1]}"
suffix="${BASH_REMATCH[5]:-}"
# what follows the numbers of a release: the pin's suffix, any rebuild number or any date
case $suffix in
  -r[1-9]*) tail_re="$rebuild_re" ;;
  -[0-9]*) tail_re="-$date_re" ;;
  *) tail_re="$suffix" ;;
esac

# as in Docker: a first part with a dot names a registry, anything else is on Docker Hub
path="$repository"
host="${repository%%/*}"
if [[ $repository == */* && $host == *.* ]]; then
  [[ $host =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$ ]] || fail 'not a registry host'
  path="${repository#*/}"
  token_host="$host"
else
  host=registry-1.docker.io
  token_host=auth.docker.io
  [[ $path == */* ]] || path="library/$path"
fi
[[ $path =~ ^[a-z0-9]+([._-]+[a-z0-9]+)*(/[a-z0-9]+([._-]+[a-z0-9]+)*)*$ ]] || fail 'not a repository name'

command -v curl >/dev/null 2>&1 || fail 'curl not found'
command -v jq >/dev/null 2>&1 || fail 'jq not found'
tmp="$(mktemp -d "${TMPDIR:-/tmp}/list-image-releases.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
token=''

# request URL [CURL_ARG...]: set $status; the answer is in $tmp/headers and $tmp/body. Follows no redirect.
request() {
  local url="$1"
  shift
  local auth=()
  [[ -z $token || $url != "https://$host/"* ]] || auth=(-H "Authorization: Bearer $token")
  status="$(curl -q -sS --globoff --proto '=https' --max-time 30 --retry 2 -D "$tmp/headers" -o "$tmp/body" \
    -w '%{http_code}' ${auth[@]+"${auth[@]}"} "$@" "$url")" || fail "cannot reach $url"
}

# header NAME: the value of each such header of the last answer, NAME in lower case
header() {
  tr -d '\r' <"$tmp/headers" | awk -v name="$1" '{
    colon = index($0, ":")
    if (colon && tolower(substr($0, 1, colon - 1)) == name) {
      value = substr($0, colon + 1)
      sub(/^[ \t]+/, "", value)
      print value
    }
  }'
}

# get a token from where the registry's challenge says, if that is the registry's own token host
login() {
  local challenge realm service
  challenge="$(header www-authenticate)"
  [[ $challenge =~ ^Bearer\ .*realm=\"([^\"]*)\" ]] || fail 'the registry asks for a login this cannot do'
  realm="${BASH_REMATCH[1]}"
  [[ $realm == "https://$token_host/"* && $realm =~ ^https://[a-z0-9.-]+/[A-Za-z0-9._/-]*$ ]] ||
    fail 'the registry names a token address on another host'
  [[ $challenge =~ service=\"([A-Za-z0-9._:-]+)\" ]] || fail 'the registry names no token service'
  service="${BASH_REMATCH[1]}"
  request "$realm?service=$service&scope=repository:$path:pull"
  [[ $status == 200 ]] || fail "the token request answered HTTP $status"
  token="$(jq -r '.token // .access_token | strings' "$tmp/body" 2>/dev/null)" || token=''
  [[ $token =~ ^[A-Za-z0-9._~+/=-]+$ ]] || fail 'the token request gave no token'
}

# get URL [CURL_ARG...]: request, logging in once if asked to
get() {
  request "$@"
  if [[ $status == 401 && -z $token ]]; then
    login
    request "$@"
  fi
}

url="https://$host/v2/$path/tags/list?n=1000"
pages=0
: >"$tmp/tags"
while [[ -n $url ]]; do
  ((++pages <= 100)) || fail 'the tag list has more than 100 pages'
  get "$url"
  [[ $status == 200 ]] || fail "the tag list answered HTTP $status"
  jq -se 'length == 1 and (.[0] | type == "object" and (.tags | type == "array") and
    all(.tags[]; type == "string" and test("\\A[A-Za-z0-9_][A-Za-z0-9._-]{0,127}\\z")))' \
    "$tmp/body" >/dev/null 2>&1 || fail 'a page of the tag list is not a list of tags'
  jq -r '.tags[]' "$tmp/body" >>"$tmp/tags"

  link="$(header link)"
  url=''
  if [[ -n $link ]]; then
    next_link='^<([^<>]*)>; *rel="?next"?$'
    [[ $link =~ $next_link ]] || fail 'the link to the next page cannot be read'
    url="${BASH_REMATCH[1]}"
    [[ $url != /* ]] || url="https://$host$url"
    [[ $url == "https://$host/v2/$path/tags/list?"* && ${url#*\?} =~ ^[A-Za-z0-9._~%=\&+-]+$ ]] ||
      fail 'the next page of the tag list is not on the registry'
  fi
done
grep -qxF -- "$pin" "$tmp/tags" || fail "the tag list does not have the pinned tag $pin"

newer="$(jq -Rrn --arg pin "$pin" --arg prefix "$prefix" --arg tail "$tail_re" '
  def version: .[($prefix | length):] | split("-")[0] | split(".") | map(tonumber);
  # 0 for a tag without a rebuild number
  def rebuild: [capture("-r(?<n>[0-9]+)\\z").n | tonumber][0] // 0;
  "(0|[1-9][0-9]{0,8})" as $n
  | [($pin | version), ($pin | rebuild)] as $base
  | [inputs | select(test("\\A" + $prefix + $n + "\\." + $n + "\\." + $n + $tail + "\\z"))]
  # the tags of one version differ in their rebuild number, of which the highest counts, or in their date
  # only, of which the least is the earliest
  | group_by(version) | .[] | (map(select(rebuild > 0)) | max_by(rebuild)) // min
  | select([version, rebuild] > $base)' "$tmp/tags")"

accept='application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json'
accept+=', application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json'
lines=''
# release tags hold no spaces or glob characters
for tag in $newer; do
  get "https://$host/v2/$path/manifests/$tag" --head -H "Accept: $accept"
  [[ $status == 200 ]] || fail "no digest for $tag: HTTP $status"
  digest="$(header docker-content-digest)"
  [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail "no digest for $tag"
  lines+="$tag $digest"$'\n'
done
printf '%s' "$lines"
