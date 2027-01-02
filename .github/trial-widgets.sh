set -e
test/install/run.sh network audio widgets
docker exec --user user --workdir /home/user/liteqube/10.Widgets -i lq-dom0 bash -c '
  POLICY=/etc/qubes/policy.d/35-liteqube-widgets.policy; L=/etc/protect/template.core-control/config/lq-tray.conf
  g() { qvm-start gui-core; qrexec-client -d gui-core root:"$1" </dev/null; qvm-shutdown gui-core; }
  show() { echo "now: $(lq-widgets) autostart=$(qvm-prefs core-control autostart) running=$(qvm-check --quiet --running core-control && echo yes) policy=$(ls $POLICY 2>/dev/null) desktop=$(ls /etc/xdg/autostart/lq-tray.desktop 2>/dev/null)"; }
  PATH=$PATH:~/bin
  echo "--- settings in core-control"; g "grep -E \"^(wifi|tor|vpn|sound|font|font-size|notify)=\" $L; ls -l /usr/share/lq-tray /usr/bin/lq-tray*"
  echo "--- settings in dom0"; grep -E "^(wifi|tor|vpn|sound|font|font-size|notify)=" /etc/liteqube/lq-tray.conf
  show; lq-widgets dom0; show; lq-widgets none; show; lq-widgets core-control; show
  echo "--- a second installation, for dom0, keeps the settings"
  sudo sed -i "s/^wifi=.*/wifi=core-net-u/" /etc/liteqube/lq-tray.conf
  mkdir -p ~/.config; echo "WIDGETS=dom0" >> ~/.config/liteqube.conf; echo "::group::install"; ./install.sh || { tail -n 12 /qubes.calls; exit 1; }; echo "::endgroup::"
  show; grep "^wifi=" /etc/liteqube/lq-tray.conf
  echo "--- install-gui.sh again keeps core-control in gui-core"; echo "::group::gui"; ( cd ../1.Base && ./install-gui.sh ) || exit 1; echo "::endgroup::"; g "ls $L"
  echo "::group::uninstall"; ./uninstall.sh; echo "::endgroup::"
  echo "--- left (should be nothing):"; ls -d /etc/liteqube /usr/local/bin/lq-tray* ~/bin/lq-widgets /qubes/core-control $POLICY /etc/xdg/autostart/lq-tray.desktop 2>/dev/null
  grep -n core-control /etc/qubes/policy.d/* /etc/qubes-rpc/policy/* 2>/dev/null
  g "find / -xdev \( -name \"*lq-tray*\" -o -name \"*liteqube-tray*\" -o -name \"*core-control*\" -o -path \"*systemd/user/*30-liteqube.conf\" \); ls /etc/qubes-rpc/liteqube.Signal*; grep core-control /etc/hosts"; true'
