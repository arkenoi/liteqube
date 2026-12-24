#!/bin/bash
# Tests of some of Liteqube's scripts, run anywhere: test/run.sh
#
# No qube, no dom0 and no network: the scripts (or the part of an installer
# named in the test) are copied to a temporary directory with their paths moved
# there, and test/fake stands in for every command that would change a system.
#
# LQ_TREE=DIR tests the scripts of another copy of the repository.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
TREE="${LQ_TREE:-${HERE}/..}"
W="$(mktemp -d "${TMPDIR:-/tmp}/lq-test.XXXXXX")" || exit 1
trap 'rm -rf "${W:?}"' EXIT
PASSED=0
FAILED=0

mkdir "${W}/bin"
for TOOL in sudo systemctl shutdown chown qvm-create qvm-prefs qvm-remove qvm-shutdown qvm-start \
            qrexec-client notify-send dbus-send ; do
    ln -s "${HERE}/fake" "${W}/bin/${TOOL}"
done
export PATH="${W}/bin:${PATH}" FAKE_DIR="${W}"
[ "$(command -v sudo)" = "${W}/bin/sudo" ] || { echo "the fake commands are not in front of the PATH" ; exit 1 ; }

# check NAME CONDITION...: the condition is a command
check()
{
    local WHAT="$1"
    shift
    if "$@" ; then
        PASSED=$((PASSED + 1))
        echo "PASS ${WHAT}"
    else
        FAILED=$((FAILED + 1))
        echo "FAIL ${WHAT}"
    fi
}
called() { grep -q -- "$1" "${W}/calls" 2>/dev/null ; }
forget() { : > "${W}/calls" ; }

# ---- the Mirage firewall's image: only the pinned build is installed --------

INSTALL="${TREE}/2.Network/install.sh"
IMAGE="default.fw-mirage/dom0/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz"

# The installer's own lines, from "is it there already" to the end of that "if",
# with the image $1 as what core-update sends
firewall_step()
{
    mkdir -p "${W}/net/${IMAGE%/*}" "${W}/kernels"
    cp "$1" "${W}/served"
    cat > "${W}/net/step.sh" <<'END'
set -e
message() { echo "$1" ; }
vm_exists() { true ; }
push_from_dir() { cp "$1/dom0/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz" "${FAKE_DIR}/kernels/vmlinuz" ; }
push_command_user() { qrexec-client -d "$1" user:"$2" ; }
YELLOW="" PREFIX="" VM_UPDATE="core-update"
END
    sed -n '/^MIRAGE_[A-Z0-9]*=/p' "${INSTALL}" >> "${W}/net/step.sh"
    [ -z "${2:-}" ] || echo "MIRAGE_SHA256='$2'" >> "${W}/net/step.sh"
    sed -n '/^dom0_download()/,/^}/p' "${TREE}/.lib/lib.sh" >> "${W}/net/step.sh"
    sed -n '/if \[\[ -e .*mirage-firewall\/vmlinuz \]\]/,/^    fi$/p' "${INSTALL}" |
        sed "s|/var/lib/qubes/vm-kernels/mirage-firewall/vmlinuz \]\]|${W}/kernels/vmlinuz ]]|" >> "${W}/net/step.sh"
    ( cd "${W}/net" && bash ./step.sh > "${W}/out" 2>&1 )
}

printf 'the pinned build\n' > "${W}/good.xen"
printf 'another build\n' > "${W}/other.xen"
GOOD="$(sha256sum < "${W}/good.xen" | cut -d' ' -f1)"

check "mirage-firewall: the pin in the installer is a sha256" \
    grep -q '^MIRAGE_SHA256="[0-9a-f]\{64\}"' "${INSTALL}"
firewall_step "${W}/other.xen" "${GOOD}"
RC=$?
check "mirage-firewall: another build than the pinned one stops the installer" [ "${RC}" -ne 0 ]
check "mirage-firewall: and is not installed" [ ! -e "${W}/kernels/vmlinuz" ]
check "mirage-firewall: nor left where a later run would take it" [ ! -e "${W}/net/${IMAGE}" ]
check "mirage-firewall: the message names the variable" grep -q MIRAGE_SHA256 "${W}/out"
rm -f "${W}/kernels/vmlinuz"
firewall_step "${W}/good.xen" "${GOOD}"
RC=$?
check "mirage-firewall: the pinned build is installed" cmp -s "${W}/good.xen" "${W}/kernels/vmlinuz"
check "mirage-firewall: and the installer goes on" [ "${RC}" -eq 0 ]
firewall_step "${W}/other.xen" "${GOOD}"
check "mirage-firewall: an image installed before is left alone" cmp -s "${W}/good.xen" "${W}/kernels/vmlinuz"
rm -f "${W}/kernels/vmlinuz"
head -c 80000000 /dev/zero > "${W}/large.xen"
firewall_step "${W}/large.xen" "$(sha256sum < "${W}/large.xen" | cut -d' ' -f1)"
check "dom0_download: no more than 64 MiB arrive in dom0" [ ! -e "${W}/kernels/vmlinuz" ]
rm -f "${W}/large.xen" "${W}/served" "${W}/net/${IMAGE}"

# ---- liteqube.TorSetAP: the caller's name stays one directory ----------------

sed -e "s|/rw/config/tor|${W}/tor/rw|" -e "s|/var/lib/tor|${W}/tor/lib|" \
    -e 's,/s\?bin/\(systemctl\|shutdown\|chown\),\1,' \
    "${TREE}/2.Network/default.first/debian-core/etc/qubes-rpc/liteqube.TorSetAP" > "${W}/TorSetAP"
if grep -q '[" ]/rw/\|/var/lib/\|/bin/systemctl' "${W}/TorSetAP" ; then
    echo "liteqube.TorSetAP: a path is not moved to the test's directory" ; exit 1
fi
tor_set_ap() { USER=root sh "${W}/TorSetAP" "$@" > "${W}/out" 2>&1 ; }
# as core-tor is after some time at the network "home"
tor_qube()
{
    rm -rf "${W:?}/tor"
    mkdir -p "${W}/tor/rw/var-lib/home" "${W}/tor/rw/var-lib/work" "${W}/tor/lib"
    echo home > "${W}/tor/rw/ap"
    echo bridges > "${W}/tor/rw/obfs4"
    echo "guards at work" > "${W}/tor/rw/var-lib/work/state"
    echo "guards at home" > "${W}/tor/lib/state"
    forget
}
is() { [ "$(cat "${W}/tor/$1" 2>/dev/null)" = "$2" ] ; }

for NAME in .. . 'a/../..' '../../lib' 'a b' '*' ; do
    tor_qube
    tor_set_ap "${NAME}"
    RC=$?
    check "TorSetAP '${NAME}': refused" [ "${RC}" -ne 0 ]
    check "TorSetAP '${NAME}': Tor keeps its state and its network" \
        eval 'is lib/state "guards at home" && is rw/ap home && ! called "stop tor" && ! called shutdown'
    tor_set_ap ''
    check "TorSetAP '${NAME}', then without a name: only home's directory is written" \
        eval 'is rw/obfs4 bridges && is rw/var-lib/work/state "guards at work" && is rw/var-lib/home/state "guards at home"'
done
for NAME in .. . ; do
    tor_qube
    echo "${NAME}" > "${W}/tor/rw/ap"
    tor_set_ap ''
    check "TorSetAP: '${NAME}' stored by an earlier version is not used as a directory" \
        eval 'is rw/obfs4 bridges && is rw/var-lib/work/state "guards at work"'
    tor_set_ap work
    check "TorSetAP: and the next network's name replaces it" eval 'is rw/ap work && is lib/state "guards at work"'
done
tor_qube
tor_set_ap ''
check "TorSetAP without a name: home's state is saved, Tor's directory emptied" \
    eval 'is rw/var-lib/home/state "guards at home" && [ ! -e "${W}/tor/lib/state" ] && called "shutdown +1"'
tor_set_ap work
check "TorSetAP with a name: that network's state is restored" \
    eval 'is lib/state "guards at work" && is rw/ap work && called "start tor"'
for NAME in 'Cafe_1.OG+5G' .hidden -n ..x ; do
    tor_qube
    tor_set_ap "${NAME}"
    check "TorSetAP '${NAME}': accepted" eval 'is rw/ap "${NAME}" && [ -d "${W}/tor/rw/var-lib/${NAME}" ]'
done

# -----------------------------------------------------------------------------

echo "${PASSED} passed, ${FAILED} failed"
[ "${FAILED}" -eq 0 ]
