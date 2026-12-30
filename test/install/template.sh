#!/bin/bash
# Makes the Docker image lq-debian-13-minimal out of the template that Qubes OS offers for download today.
# Needs root, for mounting the template's disk image.

set -e
REPO="https://yum.qubes-os.org/r4.3/templates-itl/rpm"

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
cat "$(dirname "$(find "${DIR}/rpm" -name 'root.img.part.00')")"/root.img.part.* | tar -x -C "${DIR}" --transform 's,.*/,,'
rm -r "${DIR}/rpm" "${DIR}/template.rpm"

# The third partition is the root filesystem
START="$(sfdisk --dump "${DIR}/root.img" | sed -n 's/.*img3 : start= *\([0-9]*\),.*/\1/p')"
sfdisk --dump "${DIR}/root.img"; sudo dumpe2fs -h "${DIR}/root.img?offset=$((START * 512))" || true
sudo mount -o "ro,loop,offset=$((START * 512))" "${DIR}/root.img" "${DIR}/disk"|| { sudo dmesg | tail -5; exit 1; }
sudo tar -c -C "${DIR}/disk" . | docker import - lq-debian-13-minimal
