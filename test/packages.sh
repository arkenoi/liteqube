#!/bin/bash
# Makes the packages of debian-core and installs them in the real debian-13-minimal template of Qubes OS, as a
# container. Needs what test/install/run.sh needs.

set -e
cd "$(dirname "$0")/.."
test/install/template.sh

DIR="$(mktemp -d)"
chmod 755 "${DIR}"
trap 'rm -rf "${DIR}"' EXIT
.lib/make-packages.py 1 "${DIR}/release1"
.lib/make-packages.py 1 "${DIR}/again" >/dev/null
diff -r "${DIR}/release1" "${DIR}/again" && echo "ok      the same files give the same packages"

# A later release changes a program and two settings, and has one program and one setting less
cp -r . "${DIR}/liteqube2"
MAIL="${DIR}/liteqube2/9.Mail/default"
for FILE in etc/qubes-rpc/liteqube.MailCount etc/protect/template.core-{get,send}mail/config/rc.local ; do
    echo "# release 2" >> "${MAIL}/debian-core/${FILE}"
done
rm "${MAIL}/debian-core/etc/qubes-rpc/liteqube.MailRead"
SETTING=etc/protect/whitelist.core-getmail/home/user/getmail/.any_dir
rm "${MAIL}/debian-core/${SETTING}"
echo "/${SETTING}" > "${MAIL}/removed"
sed -i -e '/liteqube\.MailRead$/d' -e '/\.any_dir$/d' "${MAIL}/permissions"
"${DIR}/liteqube2/.lib/make-packages.py" 2 "${DIR}/release2" >/dev/null

docker run --rm --network host --tmpfs /tmp:mode=1777 --tmpfs /run --volume "${DIR}:/packages:ro" --volume "${PWD}:/liteqube:ro" \
    lq-debian-13-minimal /liteqube/test/packages-in-template.sh
