set -e
N="$(git rev-parse HEAD)"; git worktree add -q /tmp/old 232b127; git worktree add -q /tmp/new "$N"
/tmp/old/test/install/run.sh rdp print
D="docker exec --user user --workdir /home/user/liteqube -i lq-dom0 bash -c"
$D 'qvm-start debian-core; qrexec-client -d debian-core root:"echo PRINTER > /etc/cups/printers.conf; mkdir -p /etc/cups/ppd; echo P > /etc/cups/ppd/a.ppd; command -v xfreerdp3; command -v cupsd; ls -d /usr/sbin/cupsd"; qvm-shutdown debian-core; qvm-prefs core-rdp template; qvm-prefs core-print template; grep core-rdp /etc/qubes/policy.d/40*'
for P in 6.RDP 8.Print .lib test ; do docker exec lq-dom0 rm -rf "/home/user/liteqube/$P"; docker cp --quiet "/tmp/new/$P" "lq-dom0:/home/user/liteqube/$P"; done
docker exec lq-dom0 chown -R user /home/user/liteqube
$D 'read() { [ "$*" = INPUT ] || builtin read "$@" ; }; export -f read
    for P in 6.RDP 8.Print ; do echo "::group::$P"; ( cd $P && ./install.sh ) || { echo "FAILED $P"; tail -n 12 /qubes.calls; exit 1; } ; echo "::endgroup::"; test/install/check.sh $P || exit 1; done
    echo "templates: $(qvm-prefs core-rdp template) $(qvm-prefs core-print template)"
    qvm-start debian-core; qvm-start gui-core
    echo "--- left in debian-core (should be nothing):"; qrexec-client -d debian-core root:"command -v xfreerdp3; command -v vncviewer; command -v zathura; ls -d /usr/sbin/cupsd /etc/protect/template.core-rdp /etc/protect/template.core-print /etc/qubes-rpc/liteqube.RDP 2>/dev/null"
    echo "--- printers in gui-core:"; qrexec-client -d gui-core root:"cat /etc/cups/printers.conf; ls /etc/cups/ppd; df -h / | tail -1; du -shx --exclude=/proc --exclude=/sys / 2>/dev/null"
    qvm-shutdown debian-core; qvm-shutdown gui-core
    for P in 8.Print 6.RDP ; do echo "::group::uninstall $P"; rm -rf /tmp/liteqube-rollback.*; ( cd $P && ./uninstall.sh ) || echo "FAILED uninstall $P"; echo "::endgroup::"; done
    qvm-start gui-core; echo "--- left in gui-core (should be nothing):"; qrexec-client -d gui-core root:"command -v xfreerdp3; command -v zathura; ls -d /usr/sbin/cupsd /etc/protect/template.core-rdp /etc/protect/template.core-print 2>/dev/null"; grep -c "core-rdp\|core-print" /etc/qubes/policy.d/40-config-liteqube.policy; true'
