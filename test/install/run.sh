#!/bin/bash
# Rehearses a new installation of Liteqube on a computer without Qubes OS:
#
#   test/install/run.sh                 all parts, and one that breaks off: see install-parts.sh
#   test/install/run.sh network usb     only these, and what they need
#   test/install/run.sh --salt          1.Base with Salt, compared with what install.sh makes: see salt-parts.sh
#
# The installers run as they are, in a container that stands for dom0. Qubes' commands there are dom0-commands, which
# starts a container for each qube, with the real debian-13-minimal template of Qubes OS in it. So files, packages and
# the order of the steps are real. Xen, the network between qubes, services and hardware are not: for those there is
# a real laptop, see test/README.md.
#
# Needs Docker, bsdtar and sudo, and an HTTP proxy at 127.0.0.1:8082, where a template expects Qubes' updates proxy.
# It removes the containers, images and volumes whose names begin with "lq-", except those that
# template.sh and salt-images.sh make.

set -e
cd "$(dirname "$0")/../.."

SALT= IMAGE=fedora:41 SCRIPT=install-parts.sh
if [ "$1" = --salt ] ; then SALT=yes IMAGE=lq-salt-dom0 SCRIPT=salt-parts.sh ; shift ; fi

test/install/template.sh
[ -z "${SALT}" ] || test/install/salt-images.sh

docker ps --all --quiet --filter name=^lq- | xargs -r docker rm --force >/dev/null
docker volume ls --quiet --filter name=^lq- | xargs -r docker volume rm >/dev/null
docker image ls --format '{{.Repository}}' 'lq-*' | grep -vxE 'lq-debian-13-minimal|lq-salt-.*' |
    xargs -r docker rmi --force >/dev/null

docker run --detach --name lq-dom0 --hostname dom0 --add-host dom0:127.0.0.1 --network host \
    --volume /var/run/docker.sock:/var/run/docker.sock \
    --volume "$(command -v docker):/usr/bin/docker:ro" "${IMAGE}" sleep infinity >/dev/null
docker cp --quiet . lq-dom0:/liteqube
# upgrade.sh has Qubes' own program check the policy
QREXEC="$(mktemp -d)"
git clone --quiet --depth 1 --branch release4.3 https://github.com/QubesOS/qubes-core-qrexec "${QREXEC}"
docker cp --quiet "${QREXEC}/qrexec" lq-dom0:/qrexec
rm -rf "${QREXEC}"
docker exec lq-dom0 /liteqube/test/install/prepare-dom0.sh
[ -z "${SALT}" ] || docker exec lq-dom0 /home/user/liteqube/test/install/prepare-salt.sh

# "read INPUT" is where an installer waits for the Enter key, the others are questions of install.sh
docker exec --user user --workdir /home/user/liteqube lq-dom0 bash -c '
    read()
    {
        case "$*" in
            INPUT) ;;
            *"Go on?"*) ANSWER=y ;;
            *"Undo "*) ANSWER="${UNDO}" ;;
            *) builtin read "$@" ;;
        esac
    }
    export -f read
    "test/install/$0" "$@"' "${SCRIPT}" "$@"
