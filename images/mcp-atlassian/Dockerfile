# mcp-atlassian on a minimal root: upstream's virtualenv, copied unchanged, on the Python it was built
# for. No shell and no package manager, but the apk database stays, so that scanners see each package.
# The first FROM names the packaged software: its version is the X.Y.Z of ./tag.
FROM ghcr.io/sooperset/mcp-atlassian:0.25.2@sha256:323d53db44e865a498430425e7541d9e4dab629a90443c17816645f9cacc949b AS upstream

FROM python:3.13.18-alpine@sha256:2dafa4c95926379dcc636436837cce19e084c7c42cf65f141e011529febca06e AS rootfs
# The libraries Python needs, in an empty root with a package database of its own. readline and gdbm
# are GPL-3.0 and the server does not use them: neither they nor the modules that link them go in.
RUN set -eu; \
    mkdir -p /rootfs/etc/apk /rootfs/tmp /rootfs/app /rootfs/usr/local/bin /rootfs/usr/local/lib; \
    cp -a /etc/apk/keys /etc/apk/repositories /rootfs/etc/apk/; \
    libs="$(apk info -qR .python-rundeps | grep -Ev '^so:lib(readline|gdbm|gdbm_compat)\.so\.')"; \
    apk add --no-cache --no-scripts --initdb --root /rootfs \
      alpine-release ca-certificates-bundle tzdata $libs; \
    if grep -E '^P:(readline|gdbm)' /rootfs/lib/apk/db/installed; then exit 1; fi; \
    rm -rf /rootfs/etc/apk/keys /rootfs/etc/apk/repositories /rootfs/var/cache/apk; \
    cd /usr/local; \
    rm -rf lib/python3.13/site-packages/pip* lib/python3.13/ensurepip lib/python3.13/idlelib \
      lib/python3.13/tkinter lib/python3.13/turtledemo lib/python3.13/turtle.py \
      lib/python3.13/config-3.13-* lib/python3.13/lib-dynload/readline.* \
      lib/python3.13/lib-dynload/_gdbm.* lib/python3.13/lib-dynload/_dbm.* \
      lib/python3.13/lib-dynload/_tkinter.*; \
    cp -a bin/python3.13 bin/python3 bin/python /rootfs/usr/local/bin/; \
    cp -a lib/python3.13 lib/libpython3*.so* /rootfs/usr/local/lib/; \
    printf 'root:x:0:0:root:/root:/sbin/nologin\napp:x:10001:10001:app:/tmp:/sbin/nologin\n' >/rootfs/etc/passwd; \
    printf 'root:x:0:\napp:x:10001:\n' >/rootfs/etc/group; \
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
# Upstream's licence comes with it, in mcp_atlassian-<version>.dist-info/licenses.
COPY --from=upstream --chown=0:0 /app/.venv /rootfs/app/.venv

FROM scratch
LABEL org.opencontainers.image.source="https://github.com/HMetcalfeW/mcp-helm-charts" \
      org.opencontainers.image.version="0.25.2-r1" \
      org.opencontainers.image.description="Unofficial repackaging of ghcr.io/sooperset/mcp-atlassian, not published by its authors"
COPY --from=rootfs /rootfs /
ENV PATH=/app/.venv/bin:/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 PYTHONUNBUFFERED=1 HOME=/tmp
WORKDIR /app
USER 10001:10001
ENTRYPOINT ["mcp-atlassian"]
