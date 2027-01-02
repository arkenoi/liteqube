#!/bin/bash
# Rehearses drafts.sh: installs Liteqube as whole44.sh does (commit BASE), in the containers of Liteqube's own rehearsal,
# puts whole44.sh's guard and notes there (machine.sh), and runs drafts.sh.   run.sh GUARD_PY LITEQUBE_TAR_GZ
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
BASE=45f324f565f5af32b81f86db5d0103072720a8b6
WORK="$(mktemp -d)"
git clone -q https://github.com/arkenoi/liteqube "${WORK}/liteqube"
git -C "${WORK}/liteqube" checkout -q "${BASE}"
mkdir "${WORK}/new" "${WORK}/drafts"
tar -C "${WORK}/new" --strip-components=1 -xzf "$2"
# the stand-ins for Qubes that upgrade.sh needs came with the pull requests
for F in run.sh prepare-dom0.sh dom0-commands qubesadmin.py ; do cp -p "${WORK}/new/test/install/${F}" "${WORK}/liteqube/test/install/" ; done
cd "${WORK}/liteqube"
sed -i 's/^QUBES_ALLOWED_TO_PRINT="personal"$/&\nUSE_MIRAGE_TOR="True"\nVPN_WG="True"/' test/install/prepare-dom0.sh
grep -q '^VPN_WG="True"' test/install/prepare-dom0.sh
curl -fsSL -o 4.VPN/files.wg/qubes-vpn.xen https://github.com/arkenoi/qubes-mirage-vpn/releases/download/v0.1.0/qubes-vpn.xen
printf '[Interface]\nPrivateKey = %s\nAddress = 10.99.0.2/32\n[Peer]\nPublicKey = %s\nEndpoint = 192.0.2.1:51820\nAllowedIPs = 0.0.0.0/0\n' \
    "$(head -c 32 /dev/urandom | base64)" "$(head -c 32 /dev/urandom | base64)" > 4.VPN/files.wg/try.conf
test/install/run.sh base network usb storage rdp print vpn mail

cp "${HERE}/../drafts.sh" "${HERE}/machine.sh" "${HERE}/front" "${WORK}/drafts/"
cp "$1" "${WORK}/drafts/guard.py"
cp "$2" "${WORK}/drafts/liteqube.tar.gz"
( cd "${WORK}/drafts" && sha256sum drafts.sh liteqube.tar.gz > SHA256SUMS )
chmod -R a+rX "${WORK}/drafts"
docker cp --quiet "${WORK}/drafts" lq-dom0:/drafts
docker exec lq-dom0 bash /drafts/machine.sh
docker exec --user user --workdir /home/user lq-dom0 bash -c '
    /drafts/drafts.sh check || exit 1
    /drafts/drafts.sh run ; RESULT=$?
    if [ "${RESULT}" != 0 ] ; then for F in ~/lq-drafts-logs/*.log ; do echo "::group::${F##*/}" ; tail -n 60 "${F}" | cut -c1-400 ; echo "::endgroup::" ; done ; fi
    exit "${RESULT}"'
