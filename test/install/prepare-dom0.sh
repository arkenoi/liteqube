#!/bin/bash
# Turns a Fedora container into a dom0 after a fresh installation of Qubes OS, as far as Liteqube's installers look
# at it. Runs in that container as root.

set -e
HERE="$(cd "$(dirname "$0")" && pwd)"

# dom0 has Python, the container has not
dnf -q -y install python3
groupadd qubes
useradd --create-home --groups qubes user
echo "user ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/user
chmod 0440 /etc/sudoers.d/user
mv /liteqube /home/user/liteqube
chown -R user:user /home/user/liteqube

for COMMAND in qvm-check qvm-clone qvm-create qvm-features qvm-ls qvm-pci qvm-pool qvm-prefs qvm-remove qvm-run \
               qvm-service qvm-shutdown qvm-start qvm-tags qvm-volume qrexec-client qubes-dom0-update qubes-prefs \
               lvresize sleep systemctl tput ; do
    ln -sf "/home/user/liteqube/${HERE#/liteqube/}/dom0-commands" "/usr/bin/${COMMAND}"
done
PATH=/usr/bin

# What upgrade.sh uses in dom0: a stand-in for the module qubesadmin, and the real qubes-policy-lint
PYTHON="$(python3 -I -c 'import site; print(site.getsitepackages()[-1])')"
mkdir -p "${PYTHON}"
cp "/home/user/liteqube/${HERE#/liteqube/}/qubesadmin.py" "${PYTHON}/"
mv /qrexec "${PYTHON}/qrexec"
printf '#!/bin/sh\nexec python3 -I -m qrexec.tools.qubes_policy_lint "$@"\n' > /usr/bin/qubes-policy-lint
chmod +x /usr/bin/qubes-policy-lint

echo "Qubes release 4.3 (R4.3)" > /etc/qubes-release
mkdir -p /qubes /etc/qubes/policy.d /etc/qubes-rpc/policy /var/lib/qubes/{appvms,vm-templates,vm-kernels} \
         /lib/systemd/user /etc/systemd/system /etc/xdg/autostart
touch /qubes.calls /etc/qubes/policy.d/50-config-{updates,input,u2f}.policy
chmod 0666 /qubes.calls
cat > /etc/yum.repos.d/qubes-dom0.repo <<'END'
[qubes-dom0-current]
#baseurl = http://yum.qubesosfasa4zl44o4tws22di6kepyzfeqv3tg4e3ztknltfxqrymdad.onion/r$releasever/current/host/fc41
metalink = https://yum.qubes-os.org/r$releasever/current/host/fc41/repodata/repomd.xml.metalink
END

# The qubes of a new Qubes OS. All templates are the minimal one here, with some of what the full Debian has
for TEMPLATE in debian-13-minimal debian-13-xfce whonix-gateway-18 whonix-workstation-18 ; do
    [ "${TEMPLATE}" = debian-13-minimal ] || docker tag lq-debian-13-minimal "lq-${TEMPLATE}"
    qvm-create --class TemplateVM --label black "${TEMPLATE}"
done
qvm-start debian-13-xfce
qrexec-client -d debian-13-xfce root:"apt-get -q update && apt-get -q -y install curl cups qubes-ctap" </dev/null
qvm-shutdown debian-13-xfce
for QUBE in default-dvm sys-net sys-firewall sys-usb personal work ; do
    qvm-create --class AppVM --template debian-13-xfce --label red "${QUBE}"
done
qvm-create --class AppVM --template whonix-gateway-18 --label black sys-whonix
qvm-create --class AppVM --template whonix-workstation-18 --label red anon-whonix
echo anon-vm > /qubes/anon-whonix/tags
qvm-prefs default-dvm template_for_dispvms True
for QUBE in sys-net sys-firewall sys-whonix ; do qvm-prefs "${QUBE}" provides_network True ; done
qvm-prefs sys-firewall netvm sys-net
qvm-prefs sys-whonix netvm sys-firewall
qvm-prefs anon-whonix netvm sys-whonix
qvm-prefs personal netvm sys-firewall
qvm-prefs work netvm sys-firewall
cat > /qubes.pci <<'END'
dom0:00_14.0  USB controller: Intel Corporation   sys-usb
dom0:00_14.3  Network controller: Intel Corporation   sys-net
dom0:00_1f.3  Audio device: Intel Corporation
END

# A WiFi network that sys-net knows
qvm-start sys-net
qrexec-client -d sys-net root:"mkdir -p /etc/NetworkManager/system-connections ;
    printf '[connection]\nid=Home\ntype=wifi\n[wifi-security]\npsk=not a secret\n' \
        > /etc/NetworkManager/system-connections/Home.nmconnection" </dev/null

# What a user puts into the installers' folders
cd /home/user/liteqube
mkdir -p 5.Storage/files/open-iscsi/nodes/target
echo "node.name = target" > 5.Storage/files/open-iscsi/nodes/target/default
chown -R user:user 5.Storage/files
echo "not an example any more" | tee -a 4.VPN/files.ssh/id_rsa >> 4.VPN/files.ovpn/server.zip
sed -i 's/A\{64\}/BBBB/' 4.VPN/files.ssh/id_rsa
mkdir -p /home/user/.config
cat > /home/user/.config/liteqube.conf <<'END'
QUBES_ALLOWED_TO_PRINT="personal"
RECEIVER_1="test pop.example.org 995 POP3SSL somebody@example.org"
SENDER_1="test smtp.example.org 465 somebody@example.org somebody@example.org"
END
chown -R user:user /home/user/.config
