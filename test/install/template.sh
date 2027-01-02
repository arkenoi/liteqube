#!/bin/bash
# Makes the Docker image lq-debian-13-minimal out of the template that Qubes OS offers for download today.
# Needs root, for mounting the template's disk image.

set -e
for REPO in "" r4.4/ rdevel/ rqubes-devel/ devel/ ; do echo "== /${REPO}" ; curl -sSL "https://yum.qubes-os.org/${REPO}" | grep -o 'href="[^"?]*"' | head -n 30 | tr '\n' ' ' ; echo ; done
for REPO in rdevel/templates-itl rdevel/templates-itl-testing r4.3/templates-itl-testing r4.3/templates-itl ; do
    REPO="https://yum.qubes-os.org/${REPO}/rpm"
    echo "${REPO}:" ; curl -sSL "${REPO}/" | grep -o '>qubes-template-[^<]*rpm' | sort -u | head -n 40
    curl -sSL "${REPO}/" | grep -q 'qubes-template-debian-13-minimal' && break
done

if docker image inspect lq-debian-13-minimal >/dev/null 2>&1 ; then
    echo "The template is there already. For a new one: docker rmi lq-debian-13-minimal"
    exit 0
fi

DIR="$(mktemp -d)"
trap 'sudo umount "${DIR}/disk" 2>/dev/null ; sudo rm -rf "${DIR}"' EXIT

RPM="$(curl -sSfL "${REPO}/" | grep -o 'qubes-template-debian-13-minimal-[0-9.-]*\.noarch\.rpm' | sort -V | tail -n 1)"
echo "Downloading ${RPM}"
curl -sSfL -o "${DIR}/template.rpm" "${REPO}/${RPM}"

# The package holds the disk image as a tar file cut into pieces
mkdir "${DIR}/rpm" "${DIR}/disk"
bsdtar -x -f "${DIR}/template.rpm" -C "${DIR}/rpm"
cat "${DIR}"/rpm/var/lib/qubes/vm-templates/debian-13-minimal/root.img.part.* |
    tar -x -C "${DIR}" --transform 's,.*/,,'
rm -r "${DIR}/rpm" "${DIR}/template.rpm"

# The third partition is the root filesystem
START="$(sfdisk --dump "${DIR}/root.img" | sed -n 's/.*img3 : start= *\([0-9]*\),.*/\1/p')"
# not read-only: the image comes with a journal that has to be replayed first
sudo mount -o "loop,offset=$((START * 512))" "${DIR}/root.img" "${DIR}/disk"
sudo tar -c -C "${DIR}/disk" . | docker import - lq-debian-13-minimal
docker run --rm lq-debian-13-minimal sh -c 'cd /etc/apt ; head -n 40 sources.list sources.list.d/* ; dpkg -l | grep qubes'
