#!/bin/bash
# Tests of lq-idle, run anywhere: test/idle.sh
# The qvm-* commands are stand-ins: QUBES is what qvm-ls shows, TAGGED the qubes with the tag.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
W="$(mktemp -d)" || exit 1
trap 'rm -rf "${W}"' EXIT
FAILED=0

mkdir "${W}/bin"
cat > "${W}/bin/qvm-ls" <<'END'
#!/bin/sh
case "$*" in
    *--tags*) echo "${TAGGED}" ;;
    *)        echo "${QUBES}" ;;
esac
END
cat > "${W}/bin/qubes-prefs" <<'END'
#!/bin/sh
echo fw-net
END
cat > "${W}/bin/qvm-shutdown" <<END
#!/bin/sh
echo "\$*" >> "${W}/stopped"
END
chmod +x "${W}/bin/"*
sed "s|/run/liteqube-idle|${W}/counts|" "${HERE}/../2.Network/default.first/dom0/usr/local/bin/lq-idle" > "${W}/lq-idle"
export PATH="${W}/bin:${PATH}" QUBES TAGGED

look() { for _ in $(seq "$1") ; do sh "${W}/lq-idle" > /dev/null ; done ; }
fresh() { rm -rf "${W}/counts" "${W}/stopped" ; touch "${W}/stopped" ; }
# expect WHAT QUBES...: these were shut down, and no others
expect()
{
    if [ "$(xargs < "${W}/stopped")" = "$2" ] ; then
        echo "PASS $1"
    else
        echo "FAIL $1: stopped '$(xargs < "${W}/stopped")', not '$2'"
        FAILED=1
    fi
}

TAGGED="core-tor
fw-tor"
NO_CLIENTS="core-net|Running|-
fw-net|Running|core-net
core-tor|Running|fw-net
fw-tor|Halted|core-tor
work|Running|fw-net"

fresh ; QUBES="${NO_CLIENTS}" ; look 2
expect "an idle qube stays up at first" ""
look 1
expect "and goes down the third time" "core-tor"

for STATE in Running Transient Paused Suspended ; do
    fresh ; QUBES="${NO_CLIENTS}
browser|${STATE}|core-tor" ; look 4
    expect "a client that is ${STATE} keeps it up" ""
done

fresh ; QUBES="${NO_CLIENTS}" ; look 2
QUBES="${NO_CLIENTS}
browser|Running|core-tor" ; look 1
QUBES="${NO_CLIENTS}" ; look 2
expect "a client in between starts the count again" ""

fresh ; QUBES="${NO_CLIENTS/fw-tor|Halted/fw-tor|Running}" ; look 3
expect "fw-tor goes first, core-tor stays up for it" "fw-tor"

fresh ; QUBES="${NO_CLIENTS}
browser|Running|core-tor-u" ; look 3
expect "a client of core-tor-u is no client of core-tor" "core-tor"

fresh ; TAGGED="" ; QUBES="${NO_CLIENTS}" ; look 4
expect "without the tag nothing is stopped" ""

fresh ; TAGGED="fw-net" ; QUBES="core-net|Running|-
fw-net|Running|core-net" ; look 4
expect "the default netvm is never stopped" ""

exit "${FAILED}"
