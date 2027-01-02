set -e
N="$(git rev-parse HEAD)"; git worktree add -q /tmp/old origin/main; git worktree add -q /tmp/new "$N"
/tmp/old/test/install/run.sh network
for P in 1.Base .lib ; do docker exec lq-dom0 rm -rf "/home/user/liteqube/$P"; docker cp --quiet "/tmp/new/$P" "lq-dom0:/home/user/liteqube/$P"; done
docker exec lq-dom0 chown -R user /home/user/liteqube
docker exec --user user --workdir /home/user/liteqube/1.Base -i lq-dom0 bash -c '
  P=/etc/qubes/policy.d/40-config-liteqube.policy; cp $P /tmp/before; ls /qubes | grep core-xorg
  echo "::group::install-gui"; ./install-gui.sh || { echo FAILED; tail -n 12 /qubes.calls; exit 1; }; echo "::endgroup::"
  echo "--- rules gone (wanted: only those with core-xorg)"; diff /tmp/before $P | grep "^[<>]"
  echo "--- left (should be nothing)"; ls /qubes | grep core-xorg; grep -rn "xorg\|Xorg" /etc/qubes/policy.d
  for Q in debian-core gui-core ; do qvm-start $Q; echo "--- $Q: should be nothing, then sizes and packages with X"
    qrexec-client -d $Q root:"ls -d /etc/protect/template.core-xorg /etc/qubes-rpc/liteqube.Xterm /etc/qubes-rpc/liteqube.SplitXorg /lib/systemd/system/liteqube-split-xorg* /usr/bin/stterm 2>/dev/null; dpkg --audit; df -h / | tail -1; dpkg-query -W -f=\"\\\${Installed-Size} \\\${Package}\n\" | grep -i \"x11\|xorg\|xserver\|libx\|gui\|mesa\|llvm\|gtk\|font\" | sort -rn | head -40" </dev/null; qvm-shutdown $Q; done
  echo "--- again: nothing to do"; echo "::group::again"; ./install-gui.sh >/tmp/again 2>&1 || { tail /tmp/again; exit 1; }; echo "::endgroup::"; grep -c REMOVING /tmp/again; true'
