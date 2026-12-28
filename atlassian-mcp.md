# atlassian-mcp: vulnerability report

Known vulnerabilities in the container images of the `atlassian-mcp` Helm chart, as Trivy reported them on 2026-12-28.

This page covers the images that the chart on `main` pins, at chart version 0.1.0. The findings are in the images, which their upstream projects build, so most can only be fixed there. A finding is a match on the version of a package. It does not say whether the server can be attacked through it.

## Main image: mcp-atlassian

Image: `ghcr.io/sooperset/mcp-atlassian:0.25.2@sha256:323d53db44e865a498430425e7541d9e4dab629a90443c17816645f9cacc949b`

| Severity | Findings | With a fix |
| --- | ---: | ---: |
| CRITICAL | 1 | 0 |
| HIGH | 10 | 9 |
| MEDIUM | 9 | 8 |
| LOW | 4 | 4 |
| UNKNOWN | 0 | 0 |
| Total | 24 | 21 |

### Reviewed findings

The maintainer has reviewed these findings and gives a statement on each, shown until its end date. They are still counted and listed here. The statements that apply on 2026-12-28:

| ID | Statement | End date |
| --- | --- | --- |
| [CVE-2026-120506](https://nvd.nist.gov/vuln/detail/CVE-2026-120506) | The server does not call orjson\.<i></i>dumps\,<i></i> where the flaw is\.<i></i> orjson is in this image for markdown\-<i></i>to\-<i></i>confluence\,<i></i> and only that package\'<i></i>s Confluence client and publisher call the function\.<i></i> The server uses just its Markdown converter\.<i></i> | 2027-03-01 |

### Findings

| Severity | ID | Package | Installed | Fixed in | Title | Where |
| --- | --- | --- | --- | --- | --- | --- |
| CRITICAL | [CVE-2026-120506](https://nvd.nist.gov/vuln/detail/CVE-2026-120506) | `orjson` | `3.11.9` | none listed | orjson\:<i></i> orjson\:<i></i> Arbitrary code execution via heap buffer overflow during JSON serialization | `app/.venv/lib/python3.13/site-packages/orjson-3.11.9.dist-info/METADATA` |
| HIGH | [CVE-2026-124747](https://nvd.nist.gov/vuln/detail/CVE-2026-124747) | `busybox` | `1.38.0-r9` | `1.38.0-r12` | busybox\:<i></i> Heap buffer overflow in wget FTP resume when the resume offset exceeds the reported file size | `alpine 3.25.1` |
| HIGH | [CVE-2026-124747](https://nvd.nist.gov/vuln/detail/CVE-2026-124747) | `busybox-binsh` | `1.38.0-r9` | `1.38.0-r12` | busybox\:<i></i> Heap buffer overflow in wget FTP resume when the resume offset exceeds the reported file size | `alpine 3.25.1` |
| HIGH | [CVE-2026-114613](https://nvd.nist.gov/vuln/detail/CVE-2026-114613) | `msgpack` | `1.1.2` | `1.2.3` | msgpack\:<i></i> msgpack\:<i></i> Denial of Service via memory leak during map deserialization | `Python` |
| HIGH | [GHSA-6v7p-g79w-8964](https://github.com/advisories/GHSA-6v7p-g79w-8964) | `msgpack` | `1.1.2` | `1.2.1` | MessagePack for Python\:<i></i> Out\-<i></i>of\-<i></i>bounds read \/<i></i> crash on Unpacker reuse after a caught error | `Python` |
| HIGH | [CVE-2026-111182](https://nvd.nist.gov/vuln/detail/CVE-2026-111182) | `orjson` | `3.11.9` | none listed | orjson\:<i></i> orjson\:<i></i> Access control bypass via JSON key cache poisoning | `app/.venv/lib/python3.13/site-packages/orjson-3.11.9.dist-info/METADATA` |
| HIGH | [CVE-2025-47273](https://nvd.nist.gov/vuln/detail/CVE-2025-47273) | `setuptools` | `70.3.0` | `78.1.1` | setuptools\:<i></i> Path Traversal Vulnerability in setuptools PackageIndex | `Python` |
| HIGH | [CVE-2026-119586](https://nvd.nist.gov/vuln/detail/CVE-2026-119586) | `sqlite-libs` | `3.54.1-r0` | `3.54.1-r1` | sqlite\:<i></i> sqlite\:<i></i> Arbitrary command execution via \.<i></i>recover command | `alpine 3.25.1` |
| HIGH | [CVE-2026-124747](https://nvd.nist.gov/vuln/detail/CVE-2026-124747) | `ssl_client` | `1.38.0-r9` | `1.38.0-r12` | busybox\:<i></i> Heap buffer overflow in wget FTP resume when the resume offset exceeds the reported file size | `alpine 3.25.1` |
| HIGH | [CVE-2026-97687](https://nvd.nist.gov/vuln/detail/CVE-2026-97687) | `urllib3` | `2.7.0` | `2.8.0` | urllib3\:<i></i> urllib3\:<i></i> Traffic interception via HTTPS proxy TLS configuration override | `Python` |
| HIGH | [CVE-2026-97689](https://nvd.nist.gov/vuln/detail/CVE-2026-97689) | `urllib3` | `2.7.0` | `2.8.0` | urllib3\:<i></i> urllib3\:<i></i> Denial of Service via unbounded memory allocation in chunk parser | `Python` |

<details>
<summary>Medium, low and unknown findings (13)</summary>

| Severity | ID | Package | Installed | Fixed in | Title | Where |
| --- | --- | --- | --- | --- | --- | --- |
| MEDIUM | [CVE-2026-38753](https://nvd.nist.gov/vuln/detail/CVE-2026-38753) | `busybox` | `1.38.0-r9` | `1.38.0-r10` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via crafted AWK script in awk\_<i></i>sub\(<i></i>\)<i></i> function | `alpine 3.25.1` |
| MEDIUM | [CVE-2026-38755](https://nvd.nist.gov/vuln/detail/CVE-2026-38755) | `busybox` | `1.38.0-r9` | `1.38.0-r13` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via heap overflow in evalcommand\(<i></i>\)<i></i> function | `alpine 3.25.1` |
| MEDIUM | [CVE-2026-38753](https://nvd.nist.gov/vuln/detail/CVE-2026-38753) | `busybox-binsh` | `1.38.0-r9` | `1.38.0-r10` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via crafted AWK script in awk\_<i></i>sub\(<i></i>\)<i></i> function | `alpine 3.25.1` |
| MEDIUM | [CVE-2026-38755](https://nvd.nist.gov/vuln/detail/CVE-2026-38755) | `busybox-binsh` | `1.38.0-r9` | `1.38.0-r13` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via heap overflow in evalcommand\(<i></i>\)<i></i> function | `alpine 3.25.1` |
| MEDIUM | [CVE-2026-111189](https://nvd.nist.gov/vuln/detail/CVE-2026-111189) | `orjson` | `3.11.9` | none listed | orjson\:<i></i> orjson\:<i></i> Information disclosure or Denial of Service via released memory buffer read | `app/.venv/lib/python3.13/site-packages/orjson-3.11.9.dist-info/METADATA` |
| MEDIUM | [CVE-2026-59890](https://nvd.nist.gov/vuln/detail/CVE-2026-59890) | `setuptools` | `70.3.0` | `83.0.0` | setuptools\:<i></i> setuptools\:<i></i> MANIFEST\.<i></i>in exclusion bypass in sdist via Unicode normalization collision \(<i></i>NFC\/<i></i>NFD\)<i></i> | `Python` |
| MEDIUM | [CVE-2026-38753](https://nvd.nist.gov/vuln/detail/CVE-2026-38753) | `ssl_client` | `1.38.0-r9` | `1.38.0-r10` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via crafted AWK script in awk\_<i></i>sub\(<i></i>\)<i></i> function | `alpine 3.25.1` |
| MEDIUM | [CVE-2026-38755](https://nvd.nist.gov/vuln/detail/CVE-2026-38755) | `ssl_client` | `1.38.0-r9` | `1.38.0-r13` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via heap overflow in evalcommand\(<i></i>\)<i></i> function | `alpine 3.25.1` |
| MEDIUM | [CVE-2026-97688](https://nvd.nist.gov/vuln/detail/CVE-2026-97688) | `urllib3` | `2.7.0` | `2.8.0` | urllib3\:<i></i> urllib3\:<i></i> Denial of Service via infinite loop during chunked Deflate decoding | `Python` |
| LOW | [CVE-2025-60876](https://nvd.nist.gov/vuln/detail/CVE-2025-60876) | `busybox` | `1.38.0-r9` | `1.38.0-r11` | busybox\:<i></i> BusyBox wget\:<i></i> HTTP request\-<i></i>target allows header injection | `alpine 3.25.1` |
| LOW | [CVE-2025-60876](https://nvd.nist.gov/vuln/detail/CVE-2025-60876) | `busybox-binsh` | `1.38.0-r9` | `1.38.0-r11` | busybox\:<i></i> BusyBox wget\:<i></i> HTTP request\-<i></i>target allows header injection | `alpine 3.25.1` |
| LOW | [GHSA-xmj3-9gf7-h52w](https://github.com/advisories/GHSA-xmj3-9gf7-h52w) | `setuptools` | `70.3.0` | `84.1.0` | setuptools\:<i></i> Windows path escape via namespace\_<i></i>packages\.<i></i>txt during legacy wheel installation Description | `Python` |
| LOW | [CVE-2025-60876](https://nvd.nist.gov/vuln/detail/CVE-2025-60876) | `ssl_client` | `1.38.0-r9` | `1.38.0-r11` | busybox\:<i></i> BusyBox wget\:<i></i> HTTP request\-<i></i>target allows header injection | `alpine 3.25.1` |

</details>

## Test image: helm-test

This image runs only during `helm test`.

Image: `supercorp/supergateway:4.5.0-uvx@sha256:43604e02daf374e461e7576640fa901b78569c2670d4fd2311737abb8b16efe9`

| Severity | Findings | With a fix |
| --- | ---: | ---: |
| CRITICAL | 1 | 1 |
| HIGH | 53 | 52 |
| MEDIUM | 46 | 46 |
| LOW | 19 | 19 |
| UNKNOWN | 0 | 0 |
| Total | 119 | 118 |

### Reviewed findings

The maintainer has reviewed these findings and gives a statement on each, shown until its end date. They are still counted and listed here. The statements that apply on 2026-12-28:

| ID | Statement | End date |
| --- | --- | --- |
| [CVE-2026-137199](https://nvd.nist.gov/vuln/detail/CVE-2026-137199) | Command injection when cross\-<i></i>spawn runs a batch file through cmd\.<i></i>exe\,<i></i> which only happens on Windows\:<i></i> GHSA\-<i></i>ghv9\-<i></i>86vm\-<i></i>4v8m says other platforms are not affected\.<i></i> This copy is part of the npm in the Linux image supercorp\/<i></i>supergateway\:<i></i>4\.<i></i>5\.<i></i>0\-<i></i>uvx\,<i></i> which has no newer release\.<i></i> | 2027-03-01 |

<details>
<summary>All findings (119)</summary>

| Severity | ID | Package | Installed | Fixed in | Title | Where |
| --- | --- | --- | --- | --- | --- | --- |
| CRITICAL | [CVE-2026-137199](https://nvd.nist.gov/vuln/detail/CVE-2026-137199) | `cross-spawn` | `7.0.6` | `7.1.0, 6.0.7` | cross\-<i></i>spawn\:<i></i> cross\-<i></i>spawn\:<i></i> Command injection on Windows when spawning batch files | `usr/local/lib/node_modules/npm/node_modules/cross-spawn/package.json` |
| HIGH | [CVE-2026-102276](https://nvd.nist.gov/vuln/detail/CVE-2026-102276) | `brace-expansion` | `2.0.2` | `5.0.10, 3.0.7, 2.1.5, 1.1.19` | brace\-<i></i>expansion\:<i></i> brace\-<i></i>expansion\:<i></i> Denial of Service via stack exhaustion from crafted brace patterns | `usr/local/lib/node_modules/npm/node_modules/brace-expansion/package.json` |
| HIGH | [CVE-2026-102278](https://nvd.nist.gov/vuln/detail/CVE-2026-102278) | `brace-expansion` | `2.0.2` | `5.0.11, 3.0.8, 2.1.6, 1.1.20` | brace\-<i></i>expansion\:<i></i> brace\-<i></i>expansion\:<i></i> Denial of Service via uncontrolled recursion in nested brace patterns | `usr/local/lib/node_modules/npm/node_modules/brace-expansion/package.json` |
| HIGH | [CVE-2026-13149](https://nvd.nist.gov/vuln/detail/CVE-2026-13149) | `brace-expansion` | `2.0.2` | `5.0.7, 1.1.16, 2.1.2` | brace\-<i></i>expansion\:<i></i> Brace\-<i></i>expansion\:<i></i> Denial of Service due to exponential\-<i></i>time complexity | `usr/local/lib/node_modules/npm/node_modules/brace-expansion/package.json` |
| HIGH | [CVE-2026-14257](https://nvd.nist.gov/vuln/detail/CVE-2026-14257) | `brace-expansion` | `2.0.2` | `5.0.8, 3.0.3, 2.1.3, 1.1.17` | brace\-<i></i>expansion\:<i></i> Brace\-<i></i>expansion\:<i></i> Denial of Service via memory exhaustion in expand\(<i></i>\)<i></i> function | `usr/local/lib/node_modules/npm/node_modules/brace-expansion/package.json` |
| HIGH | [CVE-2026-69152](https://nvd.nist.gov/vuln/detail/CVE-2026-69152) | `brace-expansion` | `2.0.2` | `1.1.18, 2.1.4, 3.0.6, 5.0.9` | brace\-<i></i>expansion\:<i></i> DoS via unbounded intermediate arrays\,<i></i> bypassing the CVE\-<i></i>2026\-<i></i>14257 mitigation | `usr/local/lib/node_modules/npm/node_modules/brace-expansion/package.json` |
| HIGH | [CVE-2026-124747](https://nvd.nist.gov/vuln/detail/CVE-2026-124747) | `busybox` | `1.37.0-r30` | `1.37.0-r34` | busybox\:<i></i> Heap buffer overflow in wget FTP resume when the resume offset exceeds the reported file size | `alpine 3.23.8` |
| HIGH | [CVE-2026-140044](https://nvd.nist.gov/vuln/detail/CVE-2026-140044) | `busybox` | `1.37.0-r30` | `1.37.0-r31` | busybox\:<i></i> BusyBox\:<i></i> Information disclosure via unconfigured HTTP daemon document root | `alpine 3.23.8` |
| HIGH | [CVE-2026-38754](https://nvd.nist.gov/vuln/detail/CVE-2026-38754) | `busybox` | `1.37.0-r30` | `1.37.0-r32` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via heap overflow in ifsbreakup\(<i></i>\)<i></i> function | `alpine 3.23.8` |
| HIGH | [CVE-2026-124747](https://nvd.nist.gov/vuln/detail/CVE-2026-124747) | `busybox-binsh` | `1.37.0-r30` | `1.37.0-r34` | busybox\:<i></i> Heap buffer overflow in wget FTP resume when the resume offset exceeds the reported file size | `alpine 3.23.8` |
| HIGH | [CVE-2026-140044](https://nvd.nist.gov/vuln/detail/CVE-2026-140044) | `busybox-binsh` | `1.37.0-r30` | `1.37.0-r31` | busybox\:<i></i> BusyBox\:<i></i> Information disclosure via unconfigured HTTP daemon document root | `alpine 3.23.8` |
| HIGH | [CVE-2026-38754](https://nvd.nist.gov/vuln/detail/CVE-2026-38754) | `busybox-binsh` | `1.37.0-r30` | `1.37.0-r32` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via heap overflow in ifsbreakup\(<i></i>\)<i></i> function | `alpine 3.23.8` |
| HIGH | [CVE-2026-137197](https://nvd.nist.gov/vuln/detail/CVE-2026-137197) | `cross-spawn` | `7.0.6` | `7.1.1, 6.0.8` | cross\-<i></i>spawn\:<i></i> cross\-<i></i>spawn\:<i></i> arbitrary command execution via improper argument escaping on Windows | `usr/local/lib/node_modules/npm/node_modules/cross-spawn/package.json` |
| HIGH | [CVE-2026-137198](https://nvd.nist.gov/vuln/detail/CVE-2026-137198) | `cross-spawn` | `7.0.6` | `7.1.0, 6.0.7` | cross\-<i></i>spawn\:<i></i> cross\-<i></i>spawn\:<i></i> Command argument injection via improper backslash escaping | `usr/local/lib/node_modules/npm/node_modules/cross-spawn/package.json` |
| HIGH | [CVE-2026-93750](https://nvd.nist.gov/vuln/detail/CVE-2026-93750) | `http-cache-semantics` | `4.2.0` | `4.3.0` | http\-<i></i>cache\-<i></i>semantics\:<i></i> http\-<i></i>cache\-<i></i>semantics\:<i></i> Information disclosure via improper Vary header wildcard validation | `usr/local/lib/node_modules/npm/node_modules/http-cache-semantics/package.json` |
| HIGH | [CVE-2026-69192](https://nvd.nist.gov/vuln/detail/CVE-2026-69192) | `ip-address` | `10.1.0` | `10.3.1` | ip\-<i></i>address\:<i></i> ip\-<i></i>address\:<i></i> Inconsistent IP address parsing leads to Server\-<i></i>Side Request Forgery \(<i></i>SSRF\)<i></i> and trust\-<i></i>boundar\.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/ip-address/package.json` |
| HIGH | [CVE-2026-107494](https://nvd.nist.gov/vuln/detail/CVE-2026-107494) | `libcrypto3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> OpenSSL\:<i></i> Denial of Service via unbounded QUIC frame queueing | `alpine 3.23.8` |
| HIGH | [CVE-2026-124709](https://nvd.nist.gov/vuln/detail/CVE-2026-124709) | `libcrypto3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> openssl\:<i></i> Denial of Service via memory leak in QUIC stream handling | `alpine 3.23.8` |
| HIGH | [CVE-2026-107494](https://nvd.nist.gov/vuln/detail/CVE-2026-107494) | `libssl3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> OpenSSL\:<i></i> Denial of Service via unbounded QUIC frame queueing | `alpine 3.23.8` |
| HIGH | [CVE-2026-124709](https://nvd.nist.gov/vuln/detail/CVE-2026-124709) | `libssl3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> openssl\:<i></i> Denial of Service via memory leak in QUIC stream handling | `alpine 3.23.8` |
| HIGH | [CVE-2026-9496](https://nvd.nist.gov/vuln/detail/CVE-2026-9496) | `pacote` | `20.0.1` | `21.5.1` | pacote\:<i></i> Pacote\:<i></i> Denial of Service via crafted spec\.<i></i>rawSpec value in addGitSha function | `usr/local/lib/node_modules/npm/node_modules/@npmcli/metavuln-calculator/node_modules/pacote/package.json` |
| HIGH | [CVE-2026-9496](https://nvd.nist.gov/vuln/detail/CVE-2026-9496) | `pacote` | `19.0.3` | `21.5.1` | pacote\:<i></i> Pacote\:<i></i> Denial of Service via crafted spec\.<i></i>rawSpec value in addGitSha function | `usr/local/lib/node_modules/npm/node_modules/pacote/package.json` |
| HIGH | [CVE-2026-33671](https://nvd.nist.gov/vuln/detail/CVE-2026-33671) | `picomatch` | `4.0.3` | `4.0.4, 3.0.2, 2.3.2` | picomatch\:<i></i> Picomatch\:<i></i> Regular Expression Denial of Service via crafted extglob patterns | `usr/local/lib/node_modules/npm/node_modules/picomatch/package.json` |
| HIGH | [CVE-2026-127109](https://nvd.nist.gov/vuln/detail/CVE-2026-127109) | `promzard` | `2.0.0` | none listed | promzard context property names allow JavaScript code injection | `usr/local/lib/node_modules/npm/node_modules/promzard/package.json` |
| HIGH | [CVE-2026-48815](https://nvd.nist.gov/vuln/detail/CVE-2026-48815) | `sigstore` | `3.1.0` | `4.1.1` | sigstore\:<i></i> Sigstore\:<i></i> Unauthorized certificates accepted due to ignored \`<i></i>certificateOIDs\`<i></i> verification option | `usr/local/lib/node_modules/npm/node_modules/sigstore/package.json` |
| HIGH | [CVE-2026-119373](https://nvd.nist.gov/vuln/detail/CVE-2026-119373) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Denial of service via heap\-<i></i>based buffer overflow in FTS5 | `alpine 3.23.8` |
| HIGH | [CVE-2026-119374](https://nvd.nist.gov/vuln/detail/CVE-2026-119374) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Arbitrary code execution via corrupted FTS5 index | `alpine 3.23.8` |
| HIGH | [CVE-2026-119379](https://nvd.nist.gov/vuln/detail/CVE-2026-119379) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Arbitrary code execution via crafted session changesets | `alpine 3.23.8` |
| HIGH | [CVE-2026-119586](https://nvd.nist.gov/vuln/detail/CVE-2026-119586) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r1` | sqlite\:<i></i> sqlite\:<i></i> Arbitrary command execution via \.<i></i>recover command | `alpine 3.23.8` |
| HIGH | [CVE-2026-124747](https://nvd.nist.gov/vuln/detail/CVE-2026-124747) | `ssl_client` | `1.37.0-r30` | `1.37.0-r34` | busybox\:<i></i> Heap buffer overflow in wget FTP resume when the resume offset exceeds the reported file size | `alpine 3.23.8` |
| HIGH | [CVE-2026-140044](https://nvd.nist.gov/vuln/detail/CVE-2026-140044) | `ssl_client` | `1.37.0-r30` | `1.37.0-r31` | busybox\:<i></i> BusyBox\:<i></i> Information disclosure via unconfigured HTTP daemon document root | `alpine 3.23.8` |
| HIGH | [CVE-2026-38754](https://nvd.nist.gov/vuln/detail/CVE-2026-38754) | `ssl_client` | `1.37.0-r30` | `1.37.0-r32` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via heap overflow in ifsbreakup\(<i></i>\)<i></i> function | `alpine 3.23.8` |
| HIGH | [CVE-2026-140118](https://nvd.nist.gov/vuln/detail/CVE-2026-140118) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> Prior to 8 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140119](https://nvd.nist.gov/vuln/detail/CVE-2026-140119) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> Prior to 8 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140229](https://nvd.nist.gov/vuln/detail/CVE-2026-140229) | `tar` | `7.5.22` | `8.0.0` | tar\:<i></i> node\-<i></i>tar\:<i></i> Denial of Service via unbounded memory allocation during archive decompression | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140230](https://nvd.nist.gov/vuln/detail/CVE-2026-140230) | `tar` | `7.5.22` | `8.0.0` | tar\:<i></i> node\-<i></i>tar\:<i></i> Denial of Service via deeply nested symbolic link path | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140231](https://nvd.nist.gov/vuln/detail/CVE-2026-140231) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> Prior to 8 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140234](https://nvd.nist.gov/vuln/detail/CVE-2026-140234) | `tar` | `7.5.22` | `8.0.0` | tar\:<i></i> node\-<i></i>tar\:<i></i> Denial of Service via improper NUL byte handling in archive names | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140235](https://nvd.nist.gov/vuln/detail/CVE-2026-140235) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> From 7\.<i></i>5\.<i></i>0 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140236](https://nvd.nist.gov/vuln/detail/CVE-2026-140236) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> Prior to 8 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140238](https://nvd.nist.gov/vuln/detail/CVE-2026-140238) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> Prior to 8 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140239](https://nvd.nist.gov/vuln/detail/CVE-2026-140239) | `tar` | `7.5.22` | `8.0.0` | tar\:<i></i> node\-<i></i>tar\:<i></i> Arbitrary file read or write via improper PAX header linkpath validation | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140240](https://nvd.nist.gov/vuln/detail/CVE-2026-140240) | `tar` | `7.5.22` | `8.0.2` | tar\:<i></i> node\-<i></i>tar\:<i></i> Denial of Service via crafted archive path handling | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140241](https://nvd.nist.gov/vuln/detail/CVE-2026-140241) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> From 7\.<i></i>5\.<i></i>2 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140242](https://nvd.nist.gov/vuln/detail/CVE-2026-140242) | `tar` | `7.5.22` | `7.5.24` | tar\:<i></i> node\-<i></i>tar\:<i></i> Denial of Service via non\-<i></i>finite PAX header size | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140244](https://nvd.nist.gov/vuln/detail/CVE-2026-140244) | `tar` | `7.5.22` | `8.0.0` | tar\:<i></i> node\-<i></i>tar\:<i></i> Information disclosure via improper symbolic link path resolution | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140245](https://nvd.nist.gov/vuln/detail/CVE-2026-140245) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> From 7\.<i></i>5\.<i></i>5 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140246](https://nvd.nist.gov/vuln/detail/CVE-2026-140246) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> Prior to 8 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140247](https://nvd.nist.gov/vuln/detail/CVE-2026-140247) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> Prior to 8 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140248](https://nvd.nist.gov/vuln/detail/CVE-2026-140248) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> From 7\.<i></i>5\.<i></i>2 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140249](https://nvd.nist.gov/vuln/detail/CVE-2026-140249) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> From 7\.<i></i>5\.<i></i>5 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140250](https://nvd.nist.gov/vuln/detail/CVE-2026-140250) | `tar` | `7.5.22` | `8.0.0` | tar\:<i></i> node\-<i></i>tar\:<i></i> Unauthorized file access via improper chained symlink validation | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140251](https://nvd.nist.gov/vuln/detail/CVE-2026-140251) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> From 7\.<i></i>5\.<i></i>2 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| HIGH | [CVE-2026-140252](https://nvd.nist.gov/vuln/detail/CVE-2026-140252) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> From 7\.<i></i>5\.<i></i>2 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| MEDIUM | [CVE-2026-48758](https://nvd.nist.gov/vuln/detail/CVE-2026-48758) | `@sigstore/core` | `2.0.0` | `3.2.1` | sigstore\-<i></i>core\:<i></i> \@<i></i>sigstore\/<i></i>core\:<i></i> Signature bypass due to incorrect encoding in preAuthEncoding | `usr/local/lib/node_modules/npm/node_modules/@sigstore/core/package.json` |
| MEDIUM | [CVE-2026-102277](https://nvd.nist.gov/vuln/detail/CVE-2026-102277) | `brace-expansion` | `2.0.2` | `5.0.12, 3.0.9, 2.1.7, 1.1.21` | brace\-<i></i>expansion\:<i></i> brace\-<i></i>expansion\:<i></i> Denial of Service via crafted brace patterns | `usr/local/lib/node_modules/npm/node_modules/brace-expansion/package.json` |
| MEDIUM | [CVE-2026-33750](https://nvd.nist.gov/vuln/detail/CVE-2026-33750) | `brace-expansion` | `2.0.2` | `5.0.5, 3.0.2, 2.0.3, 1.1.13` | brace\-<i></i>expansion\:<i></i> brace\-<i></i>expansion\:<i></i> Denial of Service via zero step value in brace pattern | `usr/local/lib/node_modules/npm/node_modules/brace-expansion/package.json` |
| MEDIUM | [CVE-2026-38753](https://nvd.nist.gov/vuln/detail/CVE-2026-38753) | `busybox` | `1.37.0-r30` | `1.37.0-r33` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via crafted AWK script in awk\_<i></i>sub\(<i></i>\)<i></i> function | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-38755](https://nvd.nist.gov/vuln/detail/CVE-2026-38755) | `busybox` | `1.37.0-r30` | `1.37.0-r34` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via heap overflow in evalcommand\(<i></i>\)<i></i> function | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-38753](https://nvd.nist.gov/vuln/detail/CVE-2026-38753) | `busybox-binsh` | `1.37.0-r30` | `1.37.0-r33` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via crafted AWK script in awk\_<i></i>sub\(<i></i>\)<i></i> function | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-38755](https://nvd.nist.gov/vuln/detail/CVE-2026-38755) | `busybox-binsh` | `1.37.0-r30` | `1.37.0-r34` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via heap overflow in evalcommand\(<i></i>\)<i></i> function | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-118773](https://nvd.nist.gov/vuln/detail/CVE-2026-118773) | `glob` | `10.5.0` | `14.0.2, 13.0.7` | glob\:<i></i> glob\:<i></i> Denial of Service \(<i></i>DoS\)<i></i> via incomplete traversal cancellation | `usr/local/lib/node_modules/npm/node_modules/glob/package.json` |
| MEDIUM | [CVE-2026-101911](https://nvd.nist.gov/vuln/detail/CVE-2026-101911) | `ip-address` | `10.1.0` | `10.7.1` | ip\-<i></i>address\:<i></i> ip\-<i></i>address\:<i></i> Denial of Service via unbounded IPv6 address parsing | `usr/local/lib/node_modules/npm/node_modules/ip-address/package.json` |
| MEDIUM | [CVE-2026-101912](https://nvd.nist.gov/vuln/detail/CVE-2026-101912) | `ip-address` | `10.1.0` | `10.7.1` | ip\-<i></i>address\:<i></i> ip\-<i></i>address\:<i></i> Access control bypass via cross\-<i></i>family subnet comparison | `usr/local/lib/node_modules/npm/node_modules/ip-address/package.json` |
| MEDIUM | [CVE-2026-101913](https://nvd.nist.gov/vuln/detail/CVE-2026-101913) | `ip-address` | `10.1.0` | `10.5.1` | ip\-<i></i>address\:<i></i> ip\-<i></i>address\:<i></i> Security bypass via incomplete IPv6 link\-<i></i>local address validation | `usr/local/lib/node_modules/npm/node_modules/ip-address/package.json` |
| MEDIUM | [CVE-2026-111997](https://nvd.nist.gov/vuln/detail/CVE-2026-111997) | `ip-address` | `10.1.0` | `10.7.4` | ip\-<i></i>address\:<i></i> ip\-<i></i>address\:<i></i> Denial of Service via excessive percent characters in IPv6 address input | `usr/local/lib/node_modules/npm/node_modules/ip-address/package.json` |
| MEDIUM | [CVE-2026-42338](https://nvd.nist.gov/vuln/detail/CVE-2026-42338) | `ip-address` | `10.1.0` | `10.1.1` | ip\-<i></i>address\:<i></i> ip\-<i></i>address\:<i></i> Cross\-<i></i>site scripting via improper HTML escaping of untrusted input | `usr/local/lib/node_modules/npm/node_modules/ip-address/package.json` |
| MEDIUM | [CVE-2026-107496](https://nvd.nist.gov/vuln/detail/CVE-2026-107496) | `libcrypto3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> openssl\:<i></i> Denial of Service via crafted EC certificate in CMS encryption | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-121482](https://nvd.nist.gov/vuln/detail/CVE-2026-121482) | `libcrypto3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> openssl\:<i></i> Denial of Service via crafted CMS or PKCS\#<i></i>7 SignedData message | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-84786](https://nvd.nist.gov/vuln/detail/CVE-2026-84786) | `libcrypto3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> OpenSSL\:<i></i> Denial of Service via NULL pointer dereference during DANE TLSA record processing | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-95691](https://nvd.nist.gov/vuln/detail/CVE-2026-95691) | `libcrypto3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> openssl\:<i></i> Denial of Service via overlapping QUIC CRYPTO frame processing | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-95692](https://nvd.nist.gov/vuln/detail/CVE-2026-95692) | `libcrypto3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> OpenSSL\:<i></i> Denial of Service via out\-<i></i>of\-<i></i>bounds read in AES\-<i></i>GCM\-<i></i>SIV | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-107496](https://nvd.nist.gov/vuln/detail/CVE-2026-107496) | `libssl3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> openssl\:<i></i> Denial of Service via crafted EC certificate in CMS encryption | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-121482](https://nvd.nist.gov/vuln/detail/CVE-2026-121482) | `libssl3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> openssl\:<i></i> Denial of Service via crafted CMS or PKCS\#<i></i>7 SignedData message | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-84786](https://nvd.nist.gov/vuln/detail/CVE-2026-84786) | `libssl3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> OpenSSL\:<i></i> Denial of Service via NULL pointer dereference during DANE TLSA record processing | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-95691](https://nvd.nist.gov/vuln/detail/CVE-2026-95691) | `libssl3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> openssl\:<i></i> Denial of Service via overlapping QUIC CRYPTO frame processing | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-95692](https://nvd.nist.gov/vuln/detail/CVE-2026-95692) | `libssl3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> OpenSSL\:<i></i> Denial of Service via out\-<i></i>of\-<i></i>bounds read in AES\-<i></i>GCM\-<i></i>SIV | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-118764](https://nvd.nist.gov/vuln/detail/CVE-2026-118764) | `minimatch` | `9.0.9` | `11.0.1` | minimatch\:<i></i> minimatch\:<i></i> Denial of Service via crafted glob pattern expansion | `usr/local/lib/node_modules/npm/node_modules/minimatch/package.json` |
| MEDIUM | [CVE-2026-140006](https://nvd.nist.gov/vuln/detail/CVE-2026-140006) | `minimatch` | `9.0.9` | `11.0.8` | minimatch is a minimal matching utility for converting glob expression \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/minimatch/package.json` |
| MEDIUM | [CVE-2026-33672](https://nvd.nist.gov/vuln/detail/CVE-2026-33672) | `picomatch` | `4.0.3` | `4.0.4, 3.0.2, 2.3.2` | picomatch\:<i></i> Picomatch\:<i></i> Data integrity compromised via method injection with crafted POSIX bracket expressions | `usr/local/lib/node_modules/npm/node_modules/picomatch/package.json` |
| MEDIUM | [CVE-2026-104844](https://nvd.nist.gov/vuln/detail/CVE-2026-104844) | `postcss-selector-parser` | `7.1.1` | `7.1.6, 6.1.5` | postcss\-<i></i>selector\-<i></i>parser\:<i></i> postcss\-<i></i>selector\-<i></i>parser\:<i></i> Denial of Service via crafted CSS selectors | `usr/local/lib/node_modules/npm/node_modules/postcss-selector-parser/package.json` |
| MEDIUM | [CVE-2026-144684](https://nvd.nist.gov/vuln/detail/CVE-2026-144684) | `postcss-selector-parser` | `7.1.1` | `6.1.6, 7.1.8` | postcss\-<i></i>selector\-<i></i>parser\:<i></i> Quadratic complexity in selector parsing allows CPU exhaustion | `usr/local/lib/node_modules/npm/node_modules/postcss-selector-parser/package.json` |
| MEDIUM | [CVE-2023-49092](https://nvd.nist.gov/vuln/detail/CVE-2023-49092) | `rsa` | `0.9.10` | `0.10.0` | RustCrypto\/<i></i>RSA is a portable RSA implementation in pure Rust\.<i></i> Due to a \.<i></i>\.<i></i>\.<i></i> | `bin/uv` |
| MEDIUM | [CVE-2023-49092](https://nvd.nist.gov/vuln/detail/CVE-2023-49092) | `rsa` | `0.9.10` | `0.10.0` | RustCrypto\/<i></i>RSA is a portable RSA implementation in pure Rust\.<i></i> Due to a \.<i></i>\.<i></i>\.<i></i> | `bin/uvx` |
| MEDIUM | [GHSA-2mjx-qc3c-rqvc](https://github.com/advisories/GHSA-2mjx-qc3c-rqvc) | `rustls` | `0.23.43` | `0.23.45` | Rustls\:<i></i> TLS 1\.<i></i>3 handshake messages incorrectly accepted across encryption level boundaries | `bin/uv` |
| MEDIUM | [GHSA-2mjx-qc3c-rqvc](https://github.com/advisories/GHSA-2mjx-qc3c-rqvc) | `rustls` | `0.23.43` | `0.23.45` | Rustls\:<i></i> TLS 1\.<i></i>3 handshake messages incorrectly accepted across encryption level boundaries | `bin/uvx` |
| MEDIUM | [GHSA-c8m5-c952-6cm4](https://github.com/advisories/GHSA-c8m5-c952-6cm4) | `rustls` | `0.23.43` | `0.23.46, 0.24.0-dev.2` | Rustls\:<i></i> Session Debug formatting exposes TLS master secrets and resumption PSKs | `bin/uv` |
| MEDIUM | [GHSA-c8m5-c952-6cm4](https://github.com/advisories/GHSA-c8m5-c952-6cm4) | `rustls` | `0.23.43` | `0.23.46, 0.24.0-dev.2` | Rustls\:<i></i> Session Debug formatting exposes TLS master secrets and resumption PSKs | `bin/uvx` |
| MEDIUM | [CVE-2026-119371](https://nvd.nist.gov/vuln/detail/CVE-2026-119371) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Denial of Service via stack exhaustion from deeply nested Common Table Expressions | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-119372](https://nvd.nist.gov/vuln/detail/CVE-2026-119372) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Denial of Service via use\-<i></i>after\-<i></i>free in full\-<i></i>text search | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-119375](https://nvd.nist.gov/vuln/detail/CVE-2026-119375) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Information disclosure via undersized WAL page size | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-119376](https://nvd.nist.gov/vuln/detail/CVE-2026-119376) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Denial of Service via stack exhaustion from chained COLLATE operators | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-119378](https://nvd.nist.gov/vuln/detail/CVE-2026-119378) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Denial of Service via use\-<i></i>after\-<i></i>free in R\-<i></i>Tree extension | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-119591](https://nvd.nist.gov/vuln/detail/CVE-2026-119591) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Denial of Service via stack exhaustion in countOfViewOptimization\(<i></i>\)<i></i> | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-38753](https://nvd.nist.gov/vuln/detail/CVE-2026-38753) | `ssl_client` | `1.37.0-r30` | `1.37.0-r33` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via crafted AWK script in awk\_<i></i>sub\(<i></i>\)<i></i> function | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-38755](https://nvd.nist.gov/vuln/detail/CVE-2026-38755) | `ssl_client` | `1.37.0-r30` | `1.37.0-r34` | busybox\:<i></i> Busybox\:<i></i> Denial of Service via heap overflow in evalcommand\(<i></i>\)<i></i> function | `alpine 3.23.8` |
| MEDIUM | [CVE-2026-140237](https://nvd.nist.gov/vuln/detail/CVE-2026-140237) | `tar` | `7.5.22` | `8.0.0` | node\-<i></i>tar is a tar archive manipulation library for Node\.<i></i>js\.<i></i> From 7\.<i></i>0\.<i></i>0 \.<i></i>\.<i></i>\.<i></i> | `usr/local/lib/node_modules/npm/node_modules/tar/package.json` |
| MEDIUM | [CVE-2026-104843](https://nvd.nist.gov/vuln/detail/CVE-2026-104843) | `uv` | `0.12.15` | `0.12.18` | uv\:<i></i> uv\:<i></i> Arbitrary code execution via malicious package extraction on Windows | `bin/uv` |
| MEDIUM | [CVE-2026-104843](https://nvd.nist.gov/vuln/detail/CVE-2026-104843) | `uv` | `0.12.15` | `0.12.18` | uv\:<i></i> uv\:<i></i> Arbitrary code execution via malicious package extraction on Windows | `bin/uvx` |
| MEDIUM | [CVE-2026-4738](https://nvd.nist.gov/vuln/detail/CVE-2026-4738) | `zlib` | `1.3.2-r1` | `1.4-r0` | Improper Restriction of Operations within the Bounds of a Memory Buffe \.<i></i>\.<i></i>\.<i></i> | `alpine 3.23.8` |
| LOW | [CVE-2025-60876](https://nvd.nist.gov/vuln/detail/CVE-2025-60876) | `busybox` | `1.37.0-r30` | `1.37.0-r34` | busybox\:<i></i> BusyBox wget\:<i></i> HTTP request\-<i></i>target allows header injection | `alpine 3.23.8` |
| LOW | [CVE-2025-60876](https://nvd.nist.gov/vuln/detail/CVE-2025-60876) | `busybox-binsh` | `1.37.0-r30` | `1.37.0-r34` | busybox\:<i></i> BusyBox wget\:<i></i> HTTP request\-<i></i>target allows header injection | `alpine 3.23.8` |
| LOW | [CVE-2026-107493](https://nvd.nist.gov/vuln/detail/CVE-2026-107493) | `libcrypto3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> openssl\:<i></i> Denial of Service via malformed PEM data in PEM\_<i></i>X509\_<i></i>INFO\_<i></i>read\_<i></i>bio\_<i></i>ex | `alpine 3.23.8` |
| LOW | [CVE-2026-120666](https://nvd.nist.gov/vuln/detail/CVE-2026-120666) | `libcrypto3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> openssl\:<i></i> Message forgery via improper processing of additional authenticated data in AES\-<i></i>SIV | `alpine 3.23.8` |
| LOW | [CVE-2026-84785](https://nvd.nist.gov/vuln/detail/CVE-2026-84785) | `libcrypto3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> OpenSSL\:<i></i> Denial of Service via unbounded out\-<i></i>of\-<i></i>order QUIC stream fragment buffering | `alpine 3.23.8` |
| LOW | [CVE-2026-88822](https://nvd.nist.gov/vuln/detail/CVE-2026-88822) | `libcrypto3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> openssl\:<i></i> Information disclosure via uninitialized memory in QUIC peer detection | `alpine 3.23.8` |
| LOW | [CVE-2026-88823](https://nvd.nist.gov/vuln/detail/CVE-2026-88823) | `libcrypto3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> OpenSSL\:<i></i> Message authentication bypass via zero\-<i></i>length AAD update | `alpine 3.23.8` |
| LOW | [CVE-2026-107493](https://nvd.nist.gov/vuln/detail/CVE-2026-107493) | `libssl3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> openssl\:<i></i> Denial of Service via malformed PEM data in PEM\_<i></i>X509\_<i></i>INFO\_<i></i>read\_<i></i>bio\_<i></i>ex | `alpine 3.23.8` |
| LOW | [CVE-2026-120666](https://nvd.nist.gov/vuln/detail/CVE-2026-120666) | `libssl3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> openssl\:<i></i> Message forgery via improper processing of additional authenticated data in AES\-<i></i>SIV | `alpine 3.23.8` |
| LOW | [CVE-2026-84785](https://nvd.nist.gov/vuln/detail/CVE-2026-84785) | `libssl3` | `3.5.9-r0` | `3.5.10-r0` | openssl\:<i></i> OpenSSL\:<i></i> Denial of Service via unbounded out\-<i></i>of\-<i></i>order QUIC stream fragment buffering | `alpine 3.23.8` |
| LOW | [CVE-2026-88822](https://nvd.nist.gov/vuln/detail/CVE-2026-88822) | `libssl3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> openssl\:<i></i> Information disclosure via uninitialized memory in QUIC peer detection | `alpine 3.23.8` |
| LOW | [CVE-2026-88823](https://nvd.nist.gov/vuln/detail/CVE-2026-88823) | `libssl3` | `3.5.9-r0` | `3.5.9-r1` | openssl\:<i></i> OpenSSL\:<i></i> Message authentication bypass via zero\-<i></i>length AAD update | `alpine 3.23.8` |
| LOW | [CVE-2026-9358](https://nvd.nist.gov/vuln/detail/CVE-2026-9358) | `postcss-selector-parser` | `7.1.1` | `6.1.3, 7.1.3` | postcss\-<i></i>selector\-<i></i>parser\:<i></i> Postcss\:<i></i> Denial of Service via uncontrolled recursion in AST Serialization | `usr/local/lib/node_modules/npm/node_modules/postcss-selector-parser/package.json` |
| LOW | [GHSA-h2v8-394m-p7vv](https://github.com/advisories/GHSA-h2v8-394m-p7vv) | `rustls` | `0.23.43` | `0.23.46, 0.24.0-dev.2` | Rustls\:<i></i> Brotli certificate decompression can allocate an attacker\-<i></i>controlled amount of memory up to 1 GiB before auth\.<i></i>\.<i></i>\.<i></i> | `bin/uv` |
| LOW | [GHSA-h2v8-394m-p7vv](https://github.com/advisories/GHSA-h2v8-394m-p7vv) | `rustls` | `0.23.43` | `0.23.46, 0.24.0-dev.2` | Rustls\:<i></i> Brotli certificate decompression can allocate an attacker\-<i></i>controlled amount of memory up to 1 GiB before auth\.<i></i>\.<i></i>\.<i></i> | `bin/uvx` |
| LOW | [GHSA-w44r-93j7-qv28](https://github.com/advisories/GHSA-w44r-93j7-qv28) | `rustls` | `0.23.43` | `0.23.46, 0.24.0-dev.2` | rustls\:<i></i> An unauthenticated ServerHello poisons the per\-<i></i>name key\-<i></i>exchange record\,<i></i> so later ClientHellos carry only a c\.<i></i>\.<i></i>\.<i></i> | `bin/uv` |
| LOW | [GHSA-w44r-93j7-qv28](https://github.com/advisories/GHSA-w44r-93j7-qv28) | `rustls` | `0.23.43` | `0.23.46, 0.24.0-dev.2` | rustls\:<i></i> An unauthenticated ServerHello poisons the per\-<i></i>name key\-<i></i>exchange record\,<i></i> so later ClientHellos carry only a c\.<i></i>\.<i></i>\.<i></i> | `bin/uvx` |
| LOW | [CVE-2026-119377](https://nvd.nist.gov/vuln/detail/CVE-2026-119377) | `sqlite-libs` | `3.53.4-r0` | `3.54.1-r0` | sqlite\:<i></i> sqlite\:<i></i> Authorization bypass via USING clause in JOIN queries | `alpine 3.23.8` |
| LOW | [CVE-2025-60876](https://nvd.nist.gov/vuln/detail/CVE-2025-60876) | `ssl_client` | `1.37.0-r30` | `1.37.0-r34` | busybox\:<i></i> BusyBox wget\:<i></i> HTTP request\-<i></i>target allows header injection | `alpine 3.23.8` |

</details>
