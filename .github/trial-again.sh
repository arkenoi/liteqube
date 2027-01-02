set -e
test/install/run.sh base
docker exec lq-dom0 dnf -q -y install diffutils
docker exec --user user --workdir /home/user/liteqube/1.Base -i lq-dom0 bash -c '
  g() { qrexec-client -d gui-core root:"$1" ; }
  qvm-start gui-core; L="find /etc /usr/lib/qubes /root /lib/systemd/system -type f -o -type l | sort | xargs -d \"\\n\" stat -c \"%n %U %G %a %s\""
  g "$L" > /tmp/before
  g "echo old > /etc/qubes-rpc/liteqube.Shell; rm /etc/protect/vm-boot-protect.sh; echo \"# mine\" >> /etc/apt/sources.list; echo MAIN >> /etc/protect/settings.gui-core"; qvm-shutdown gui-core
  time ./install-gui.sh || { tail /qubes.calls; exit 1; }
  qvm-start gui-core; g "$L" > /tmp/after; echo "--- differences (wanted: only the two settings, apt lists and logs):"; diff /tmp/before /tmp/after || true
  g "cat /etc/qubes-rpc/liteqube.Shell" | diff - ../1.Base/default/debian-core/etc/qubes-rpc/liteqube.Shell && echo "ok Shell"; g "tail -1 /etc/apt/sources.list; tail -1 /etc/protect/settings.gui-core; ls /etc/protect"'
