#!/bin/bash
# Installs 1.Base and 2.Network twice in the container that stands for dom0, with install.sh and with salt/install.sh,
# and compares.
# Salt also runs on top of install.sh's installation, a second time on top of its own, and when all parts are there.
# Started by run.sh --salt

cd "$(dirname "$0")/../.." || exit 1
. .lib/lib.sh
RESULT=/tmp/result

stop()
{
    echo "FAILED: $1. The last commands, with their exit codes:"
    tail -n 12 /qubes.calls
    exit 1
}

# quietly WHAT COMMAND...: GitHub shows the output folded up under one line
quietly()
{
    echo "::group::$1"
    "${@:2}" 2>&1 | tee /tmp/log
    STATUS="${PIPESTATUS[0]}"
    echo "::endgroup::"
    [ "${STATUS}" -eq 0 ] || stop "$1"
}

# save NAME: write down what the installation has made, in files that can be compared
save()
{
    local DIR="${RESULT}/$1" QUBE FILE SETTING
    mkdir -p "${DIR}"
    for QUBE in "${VM_CORE}" "${VM_GUI}" ; do
        qvm-start "${QUBE}"
        # Left out: what differs from one run to the next, and the caches of Python
        qrexec-client -d "${QUBE}" root:"/bin/bash" > "${DIR}/${QUBE}.files" <<'LIST'
cd /
find . -xdev \( -path ./proc -o -path ./sys -o -path ./dev -o -path ./run -o -path ./tmp -o -path ./var/tmp \
    -o -path ./var/cache -o -path ./var/lib/apt -o -path ./var/lib/dpkg -o -path ./var/log -o -name __pycache__ \
    -o -path ./rw \) -prune -o -printf '%M %u %g %p %l\n' | sort -k 4
find etc root usr/lib/systemd home -xdev -type f ! -name 'ld.so.cache' -print0 | sort -z | xargs -0 sha256sum
LIST
        qrexec-client -d "${QUBE}" root:"dpkg-query -W ; echo ; apt-mark showmanual" </dev/null > "${DIR}/${QUBE}.packages"
        qvm-shutdown "${QUBE}"
    done
    qvm-start "${VM_KEYS}"
    qrexec-client -d "${VM_KEYS}" root:"find /home/user -type f -exec sha256sum {} + | sort -k 2" </dev/null > "${DIR}/${VM_KEYS}"
    qvm-shutdown "${VM_KEYS}"
    for FILE in /qubes/*/* ; do
        QUBE="$(basename "$(dirname "${FILE}")")"
        [[ "${FILE##*/}" = @(running|changed) ]] || echo "${QUBE} ${FILE##*/}=$(cat "${FILE}")"
    done > "${DIR}/qubes"
    for SETTING in default_netvm updatevm clockvm ; do
        echo "${SETTING} $(qubes-prefs --get "${SETTING}")"
    done > "${DIR}/defaults"
    sort /qubes.pci > "${DIR}/cards"
    sort "${LQ_POLICYFILE}" > "${DIR}/rules"
    ( cd / && sudo find etc/qubes-rpc etc/qubes etc/dnf/dnf.conf etc/yum.repos.d/qubes-dom0.repo var/lib/qubes/vm-kernels \
        home/user/bin -type f -printf '%M %u %p ' -exec sha256sum {} \; ) |
        grep -v "${LQ_POLICYFILE}" | sort -k 3 > "${DIR}/dom0"
}

# compare WHAT ONE OTHER
compare()
{
    echo "--- $1"
    if diff -r "${RESULT}/$2" "${RESULT}/$3" ; then
        echo "ok      none"
    else
        FAILED=1
    fi
}

quietly "install.sh base network" ./install.sh base network
save install.sh
quietly "salt/install.sh on top of it" salt/install.sh network
save both
compare "What Salt changes in an installation by install.sh (>)" install.sh both
quietly "2.Network/uninstall.sh" bash -c 'cd 2.Network && ./uninstall.sh'
quietly "1.Base/uninstall.sh" bash -c 'cd 1.Base && ./uninstall.sh'

quietly "salt/install.sh, the first time" salt/install.sh
test/install/check.sh 1.Base || exit 1
quietly "salt/install.sh network, the first time" salt/install.sh network
test/install/check.sh 2.Network || exit 1
save salt
compare "Differences between install.sh (<) and Salt (>)" install.sh salt

quietly "salt/install.sh network again" salt/install.sh network
if grep -E '^ *Changes: +[^ ]|changed=[1-9]' /tmp/log ; then
    echo "FAILED  the second run changed something, see above"
    FAILED=1
else
    echo "ok      the second run changed nothing"
fi

quietly "install.sh, the other parts" ./install.sh usb storage rdp audio print vpn mail
save all
quietly "salt/install.sh on top of them" salt/install.sh network
save all-and-salt
compare "What Salt changes in an installation with all parts (>)" all all-and-salt
exit "${FAILED:-0}"
