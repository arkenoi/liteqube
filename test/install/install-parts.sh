#!/bin/bash
# Installs Liteqube in the container that stands for dom0, with the install.sh at the top: install-parts.sh [PART...]
# Without a PART: all of them, and on the way 3.USB breaks off once.

cd "$(dirname "$0")/../.." || exit 1
LOG=/tmp/install.log

stop()
{
    echo "FAILED: $1. The last commands, with their exit codes:"
    tail -n 12 /qubes.calls
    exit 1
}

# install PART...: as a user would. GitHub shows the output folded up under one line
install()
{
    echo "::group::./install.sh $*"
    ./install.sh "$@" 2>&1 | tee "${LOG}"
    RESULT="${PIPESTATUS[0]}"
    echo "::endgroup::"
    return "${RESULT}"
}

# What install.sh said it was installing, in that order
installed() { sed -n 's/.*INSTALLING \([0-9]\.[A-Za-z]*\)$/\1/p' "${LOG}" | xargs ; }

if [ $# -gt 0 ] ; then
    install "$@" || stop "install.sh"
    for PART in $(installed) ; do
        test/install/check.sh "${PART}" || exit 1
    done
    exit 0
fi

echo "--- A part breaks off: the parts before it are installed, by number, and those it needs too"
CUSTOM=3.USB/custom/custom.sh       # 3.USB/install.sh runs it near its end
mv "${CUSTOM}" /tmp/custom.sh
printf '#!/bin/bash\nexit 1\n' > "${CUSTOM}"
chmod +x "${CUSTOM}"
install usb network && stop "install.sh did not notice that 3.USB broke off"
[ "$(installed)" = "1.Base 2.Network 3.USB" ] || stop "installed were: $(installed)"
grep -q "3.USB WAS NOT INSTALLED COMPLETELY" "${LOG}" || stop "install.sh stopped for another reason"
! grep -q "STILL NO NETWORK" "${LOG}" || stop "core-update does not download"
echo "ok      1.Base and 2.Network are installed, 3.USB broke off"
test/install/check.sh 1.Base || exit 1
test/install/check.sh 2.Network || exit 1

echo "--- The next run asks for remove.sh first"
install rdp && stop "install.sh went on although 3.USB is half installed"
grep -q "installation of usb did not finish" "${LOG}" || stop "install.sh stopped for another reason"
[ -z "$(installed)" ] || stop "installed were: $(installed)"
echo "ok      it refuses"

echo "--- After remove.sh, 3.USB can be installed. It breaks off again, and install.sh undoes it"
echo "::group::./remove.sh usb"
./remove.sh usb || stop "./remove.sh usb"
echo "::endgroup::"
UNDO=y install usb && stop "install.sh did not notice that 3.USB broke off"
grep -q "3.USB IS UNDONE" "${LOG}" || stop "install.sh did not undo 3.USB"
[ ! -e ~/.liteqube-unfinished ] || stop "install.sh still takes 3.USB for half installed"
echo "ok      it is undone"

echo "--- The next run installs it, without remove.sh"
mv /tmp/custom.sh "${CUSTOM}"
for PART in usb vpn storage rdp audio print mail ; do
    install "${PART}" || stop "install.sh ${PART}"
    test/install/check.sh "$(installed)" || FAILED=1
done

echo "--- The settings in ~/.config/liteqube.conf win over those in the installers"
RULES="$(grep PrintFile /etc/qubes/policy.d/40-config-liteqube.policy)"
[[ "${RULES}" = *personal* && "${RULES}" != *work* ]] || stop "QUBES_ALLOWED_TO_PRINT was ignored: ${RULES}"
echo "ok      only personal may print"

echo "--- Upgrading an old installation"
test/install/upgrade-parts.sh || FAILED=1

echo "--- Uninstalling one part leaves the others complete"
test/install/uninstall-parts.sh || FAILED=1
exit "${FAILED:-0}"
