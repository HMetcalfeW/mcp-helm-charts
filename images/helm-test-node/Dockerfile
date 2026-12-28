# Node.js alone on a minimal root, for the charts' helm test. No shell and no package manager, but the
# apk database stays, so that scanners see each package.
# The first FROM names the packaged software: its version is the X.Y.Z of ./tag.
# Node's licence is copied from the amd64 image: the arm64 variant of the official image has none.
ARG LICENCE_PLATFORM=linux/amd64

FROM node:24.24.0-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f AS rootfs
# The libraries Node.js needs, in an empty root with a package database of its own.
RUN set -eu; \
    mkdir -p /rootfs/etc/apk /rootfs/tmp /rootfs/usr/local/bin; \
    cp -a /etc/apk/keys /etc/apk/repositories /rootfs/etc/apk/; \
    apk add --no-cache --no-scripts --initdb --root /rootfs \
      alpine-release ca-certificates-bundle libstdc++ libatomic; \
    rm -rf /rootfs/etc/apk/keys /rootfs/etc/apk/repositories /rootfs/var/cache/apk; \
    cp -a /usr/local/bin/node /rootfs/usr/local/bin/; \
    printf 'root:x:0:0:root:/root:/sbin/nologin\nnode:x:10001:10001:node:/tmp:/sbin/nologin\n' >/rootfs/etc/passwd; \
    printf 'root:x:0:\nnode:x:10001:\n' >/rootfs/etc/group; \
    chmod 1777 /rootfs/tmp
# The list of the Alpine packages, made from the root's own apk database, and the texts of the GPL
# family licences they name, from Alpine's spdx-licenses-text package.
RUN set -eu; \
    apk add --no-cache spdx-licenses-text; \
    db=/rootfs/lib/apk/db/installed; list=/rootfs/usr/share/licenses/alpine-packages.txt; \
    mkdir -p /rootfs/usr/share/licenses/spdx; \
    printf '%s\n' \
      'The Alpine packages below keep their own licences, as named. GPL family texts are in ./spdx.' \
      'Alpine publishes their build recipes at https://gitlab.alpinelinux.org/alpine/aports, by commit,' \
      "and their source archives at https://distfiles.alpinelinux.org/distfiles/v$(cut -d. -f1,2 /etc/alpine-release)/" \
      '' >"$list"; \
    printf 'package\tversion\tlicence\tproject\taports commit\n' >>"$list"; \
    awk '/^P:/ { p = substr($0, 3) } /^V:/ { v = substr($0, 3) } /^L:/ { l = substr($0, 3) } \
      /^U:/ { u = substr($0, 3) } /^c:/ { c = substr($0, 3) } \
      /^$/ { print p "\t" v "\t" l "\t" u "\t" c; p = v = l = u = c = "" }' "$db" >/tmp/packages; \
    [ "$(wc -l </tmp/packages)" -eq "$(grep -c '^P:' "$db")" ]; \
    sort /tmp/packages >>"$list"; \
    for id in $(sed -n 's/^L://p' "$db" | tr ' ()' '\n' | grep -E '^(A|L)?GPL-' | sort -u); do \
      cp "/usr/share/spdx/text/$id.txt" /rootfs/usr/share/licenses/spdx/; \
    done

FROM --platform=$LICENCE_PLATFORM node:24.24.0-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f AS licence

FROM scratch
LABEL org.opencontainers.image.source="https://github.com/HMetcalfeW/mcp-helm-charts" \
      org.opencontainers.image.version="24.24.0-r1" \
      org.opencontainers.image.description="Unofficial repackaging of the official node image (docker.io/library/node): Node.js alone"
COPY --from=rootfs /rootfs /
COPY --from=licence /usr/local/LICENSE /usr/local/LICENSE
ENV PATH=/usr/local/bin:/usr/bin:/bin
USER 10001:10001
ENTRYPOINT ["node"]
