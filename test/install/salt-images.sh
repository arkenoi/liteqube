#!/bin/bash
# Makes the Docker images lq-salt-dom0 and lq-salt-mgmt: Fedora with the Salt packages that Qubes OS has in dom0 and
# in default-mgmt-dvm today. Only those, without the rest of Qubes that they ask for.

set -e

if docker image inspect lq-salt-dom0 lq-salt-mgmt >/dev/null 2>&1 ; then
    echo "The images with Salt are there already. For new ones: docker rmi lq-salt-dom0 lq-salt-mgmt"
    exit 0
fi

DIR="$(mktemp -d)"
trap 'rm -rf "${DIR}"' EXIT
curl -sSfL -o "${DIR}/key" https://keys.qubes-os.org/keys/qubes-release-4.3-signing-key.asc
for SYSTEM in host vm ; do
    cat <<END
[qubes-${SYSTEM}]
name = Qubes OS, ${SYSTEM}
baseurl = https://yum.qubes-os.org/r4.3/current/${SYSTEM}/fc41
gpgkey = file:///etc/pki/rpm-gpg/qubes
gpgcheck = 1
END
done > "${DIR}/qubes.repo"

# dnf download leaves the signature to rpm -K. The packages' own scripts would start Salt already now
cat > "${DIR}/Dockerfile" <<'END'
FROM fedora:41 AS base
COPY key /etc/pki/rpm-gpg/qubes
COPY qubes.repo /etc/yum.repos.d/
RUN rpm --import /etc/pki/rpm-gpg/qubes && mkdir /rpms && dnf -q -y --disable-repo='qubes-*' install dnf5-plugins

FROM base AS dom0
RUN dnf -q -y --disable-repo=qubes-vm install salt salt-minion sudo
RUN cd /rpms && dnf -q --disable-repo=qubes-vm download qubes-mgmt-salt{,-config,-admin-tools,-base,-base-config} \
        qubes-mgmt-salt-base-{topd,overrides,overrides-libs} qubes-mgmt-salt-dom0{,-qvm,-update,-virtual-machines} \
    && rpm -K *.rpm && rpm -i --nodeps --noscripts *.rpm && cp /etc/salt/minion.dom0.conf /etc/salt/minion

FROM base AS mgmt
RUN dnf -q -y --disable-repo=qubes-host install salt salt-ssh
RUN cd /rpms && dnf -q --disable-repo=qubes-host download qubes-mgmt-salt-vm-connector \
    && rpm -K *.rpm && rpm -i --nodeps --noscripts *.rpm && useradd --create-home user
END
docker build --progress plain --target dom0 --tag lq-salt-dom0 "${DIR}"
docker build --progress plain --target mgmt --tag lq-salt-mgmt "${DIR}"
