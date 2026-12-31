#!/bin/bash
# Rehearses a new installation of Liteqube on a computer without Qubes OS:
#
#   test/install/run.sh                     all parts, one after the other
#   test/install/run.sh 1.Base 2.Network    only these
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
PARTS="${*:-1.Base 2.Network 3.USB 4.VPN 5.Storage 6.RDP 7.Audio 8.Print 9.Mail}"

test/install/template.sh

docker ps --all --quiet --filter name=^lq- | xargs -r docker rm --force >/dev/null
docker volume ls --quiet --filter name=^lq- | xargs -r docker volume rm >/dev/null
docker image ls --format '{{.Repository}}' 'lq-*' | grep -vx lq-debian-13-minimal |
    xargs -r docker rmi --force >/dev/null

docker run --detach --name lq-dom0 --network host --volume /var/run/docker.sock:/var/run/docker.sock \
    --volume "$(command -v docker):/usr/bin/docker:ro" fedora:41 sleep infinity >/dev/null
docker cp --quiet . lq-dom0:/liteqube
docker exec lq-dom0 /liteqube/test/install/prepare-dom0.sh

# "read INPUT" is where an installer waits for the Enter key
in_dom0()
{
    docker exec --user user --workdir "/home/user/liteqube/$1" lq-dom0 bash -c '
        read() { [ "$*" = INPUT ] || builtin read "$@" ; }
        export -f read
        '"$2"
}

FAILED=0
for PART in ${PARTS} ; do
    echo "::group::${PART}"
    if ! in_dom0 "${PART}" ./install.sh ; then
        echo "::endgroup::"
        echo "FAILED: ${PART}/install.sh stopped before its end. The last commands, with their exit codes:"
        docker exec lq-dom0 tail -n 12 /qubes.calls
        exit 1
    fi
    echo "::endgroup::"
    echo "${PART} is installed"
    in_dom0 test/install "./check.sh ${PART}" || FAILED=1
done
exit "${FAILED}"
