#!/bin/bash
# Rehearses a new installation of Liteqube on a computer without Qubes OS:
#
#   test/install/run.sh                 all parts, and one that breaks off: see install-parts.sh
#   test/install/run.sh network usb     only these, and what they need
#
# The installers run as they are, in a container that stands for dom0. Qubes' commands there are dom0-commands, which
# starts a container for each qube, with the real debian-13-minimal template of Qubes OS in it. So files, packages and
# the order of the steps are real. Xen, the network between qubes, services and hardware are not: for those there is
# a real laptop, see test/README.md.
#
# Needs Docker, bsdtar and sudo, and an HTTP proxy at 127.0.0.1:8082, where a template expects Qubes' updates proxy.
# It removes the containers, images and volumes whose names begin with "lq-", except the template's image.

set -e
cd "$(dirname "$0")/../.."

test/install/template.sh

docker ps --all --quiet --filter name=^lq- | xargs -r docker rm --force >/dev/null
docker volume ls --quiet --filter name=^lq- | xargs -r docker volume rm >/dev/null
docker image ls --format '{{.Repository}}' 'lq-*' | grep -vx lq-debian-13-minimal |
    xargs -r docker rmi --force >/dev/null

docker run --detach --name lq-dom0 --network host --volume /var/run/docker.sock:/var/run/docker.sock \
    --volume "$(command -v docker):/usr/bin/docker:ro" fedora:41 sleep infinity >/dev/null
docker cp --quiet . lq-dom0:/liteqube
# upgrade.sh has Qubes' own program check the policy
QREXEC="$(mktemp -d)"
git clone --quiet --depth 1 --branch release4.3 https://github.com/QubesOS/qubes-core-qrexec "${QREXEC}"
docker cp --quiet "${QREXEC}/qrexec" lq-dom0:/qrexec
rm -rf "${QREXEC}"
docker exec lq-dom0 /liteqube/test/install/prepare-dom0.sh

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
    test/install/install-parts.sh "$@"' run.sh "$@"
