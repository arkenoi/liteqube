#!/bin/bash
# Makes Qubes' Salt work in the container that stands for dom0, after prepare-dom0.sh. Runs there as root. The Salt in it
# is the real one of Qubes OS, see salt-images.sh, and so are qubesctl and what it does to set up a template: it gets a
# container of its own, lq-mgmt, which runs salt-ssh as the disposable default-mgmt-dvm does. Only the library between
# them and dom0's qubes is a stand-in, in the folder salt.

set -e
HERE="$(cd "$(dirname "$0")" && pwd)"

ln -sf "$(readlink /usr/bin/qvm-check)" /usr/bin/qvm-template
cp -r "${HERE}/salt/qubesadmin" "$(python3 -c 'import sys; print(sys.path[-1])')/"
qvm-create --class AppVM --template debian-13-minimal --label black default-mgmt-dvm
mkdir -p /run/qubes/policy.d /var/log/qubes
echo dom0 > /etc/salt/minion_id
# Salt goes by this when it looks for Qubes' way to install packages in dom0
echo "virtual: Qubes" > /etc/salt/grains

docker create --name lq-mgmt --network host --volume /var/run/docker.sock:/var/run/docker.sock \
    --volume "$(docker inspect lq-dom0 --format '{{range .Mounts}}{{if eq .Destination "/usr/bin/docker"}}{{.Source}}{{end}}{{end}}'):/usr/bin/docker:ro" \
    lq-salt-mgmt sleep infinity >/dev/null
docker cp -q "${HERE}/salt/qrexec-client-vm" lq-mgmt:/usr/bin/
docker cp -q "${HERE}/salt/qubesdb-read" lq-mgmt:/usr/bin/
mkdir /tmp/lq-salt
cp "${HERE}"/salt/system* /tmp/lq-salt/
docker cp -q /tmp/lq-salt lq-mgmt:/usr/share/

qubesctl saltutil.sync_all >/dev/null 2>&1
