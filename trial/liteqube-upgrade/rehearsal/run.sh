#!/bin/bash
# run.sh d18 rehearses d18.sh, run.sh 098 the test in ../../liteqube-upgrade-from-098, and run.sh 098-kept
# the same on an installation that whole44.sh made, beside older qubes that have to stay as they are:
# installs Liteqube with its own rehearsal (test/install/run.sh in the liteqube repository), turns the
# result into something like a real machine (machine.sh), and runs d18.sh with the real upgrade.sh there, also back.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
COMMIT="$(sed -n 's/^COMMIT=//p' "${HERE}/../d18.sh")"
[ "$1" = d18 ] || COMMIT="$(sed -n 's/^MAIN_SHA=.*# //p' "${HERE}/../../liteqube-upgrade-from-098/from-098.sh")"
git clone -q https://github.com/arkenoi/liteqube "${WORK}/liteqube"
git -C "${WORK}/liteqube" checkout -q "${COMMIT}"
git clone -q --depth 1 https://github.com/arkenoi/fata-morgana "${WORK}/fata-morgana"
git clone -q --depth 1 -b release4.3 https://github.com/QubesOS/qubes-core-qrexec "${WORK}/qrexec"
# a guess at the parts it has; each one costs disk space and time
PARTS="base network usb vpn audio"
[ "$1" = d18 ] || PARTS="base network usb"      # from-098.sh installs 0.98's 7.Audio
"${WORK}/liteqube/test/install/run.sh" ${PARTS}

mkdir "${WORK}/rig"
cp "${HERE}"/* "${HERE}/../d18.sh" "${WORK}/fata-morgana/gvpool/dom0/30-gvpool.policy.in" \
   "${WORK}/fata-morgana/gvpool/dom0/31-gvpool.policy" "${WORK}/rig/"
cp -R "${WORK}/qrexec/qrexec" "${WORK}/rig/qrexec"
# the files of the last published release: an installation that is older than the release d18.sh brings
git -C "${WORK}/liteqube" archive --prefix=old/ 0.98 | tar -x -C "${WORK}/rig"
docker cp --quiet "${WORK}/rig" lq-dom0:/rig
docker exec lq-dom0 bash /rig/machine.sh
if [ "$1" = d18 ] ; then
    docker exec --user user --workdir /home/user lq-dom0 bash /rig/rehearse.sh
    exit
fi

mkdir "${WORK}/098"
cp "${HERE}"/../../liteqube-upgrade-from-098/* "${WORK}/098/"
curl -sfL "https://github.com/arkenoi/liteqube/archive/${COMMIT}.tar.gz" -o "${WORK}/098/liteqube-main.tar.gz"
curl -sfL "https://github.com/arkenoi/liteqube/archive/$(git -C "${WORK}/liteqube" rev-parse '0.98^{commit}').tar.gz" -o "${WORK}/098/liteqube-0.98.tar.gz"
chmod -R a+rX "${WORK}/098"
docker cp --quiet "${WORK}/098" lq-dom0:/098
if [ "$1" = 098-kept ] ; then
    docker exec --user user --workdir /home/user lq-dom0 bash -c '
        mkdir lq-whole ; printf "%s\n" sys-net sys-firewall personal anon-whonix gvp-backend > lq-whole/foreign
        for Q in $(cat lq-whole/foreign) ; do [ ! -d "/qubes/${Q}" ] || qvm-start "${Q}" ; done ; : > /qubes.log
        for Q in $(cat lq-whole/foreign) ; do [ ! -e "/qubes/${Q}/running" ] || echo "${Q}" ; done | tee before'
fi
docker exec --user user --workdir /home/user lq-dom0 bash -c 'bash /098/from-098.sh run ; R=$? ; ls -d ~/lq-* ~/.liteqube-upgrade/* ; qvm-ls --raw-list | grep "^lq-" ;
    if [ -e before ] ; then
        for Q in $(cat before) ; do [ -e "/qubes/${Q}/running" ] || { echo "FAILED: ${Q} is off" ; R=1 ; } ; done
        ! grep -E "qvm-(shutdown|start|remove|prefs).* ($(paste -sd "|" before))( |$)" /qubes.log || { echo "FAILED: an older qube was touched" ; R=1 ; }
    fi
    exit $R'
