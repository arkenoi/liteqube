# Tests

| What | Where it runs | How long |
|---|---|---|
| `test/check-files.sh`: scripts can be parsed, lists of files are complete | anywhere, and on GitHub for every change | seconds |
| `test/install/run.sh`: all nine installers in a stand-in for dom0 | any Linux with Docker, and on GitHub for every change | TIME |
| A new installation on a real laptop, below | a laptop with Qubes OS 4.3 that holds nothing you need | about two hours |

The first two find mistakes in the installers, and changes in Debian or Qubes OS that break them; the second also runs
once a week for that. They say nothing about what needs Xen or hardware: network cards, qubes that start at the same
moment, disks being shrunk, Tor, USB. That is what the laptop is for.

## Before a release: a new installation on a laptop

Everything on the laptop may get lost. Use one with Qubes OS 4.3 as its installer leaves it: `sys-net`,
`sys-firewall`, `sys-usb`, `sys-whonix`, and the qubes `personal` and `work`.

**1. Start clean.** If Liteqube is installed, remove it, last part first, and bring the usual network back:

    cd ~/liteqube
    for PART in 9.Mail 8.Print 7.Audio 6.RDP 5.Storage 4.VPN 3.USB 2.Network 1.Base ; do
        (cd ${PART} && ./uninstall.sh)
    done
    qvm-ls | grep -E 'core-|fw-'                         # nothing may be left
    sudo dnf remove qubes-template-debian-13-minimal     # so that the installer fetches today's
    qvm-start sys-firewall

**2. Take the release as a user gets it:** the archive from GitHub, unpacked in dom0, not a copy of your working
directory. Change only the settings that the laptop needs (WiFi or wired, VPN, iSCSI), and write them down.

    qvm-run --pass-io QUBE 'cat liteqube-VERSION.tar.gz' > liteqube.tar.gz
    tar -xf liteqube.tar.gz

**3. Install** one part after the other, and keep what they print:

    cd ~/liteqube
    for PART in 1.Base 2.Network 3.USB 4.VPN 5.Storage 6.RDP 7.Audio 8.Print 9.Mail ; do
        (cd ${PART} && ./install.sh 2>&1 ; echo "exit code $?") | tee ~/install-${PART}.log
        tail -n 1 ~/install-${PART}.log | grep -qx 'exit code 0' || break
    done

An installer has to end with `DONE!` and exit code 0. If one stops, note the last lines, fix the fault in the
repository, and begin again with step 1. A run that was repaired by hand does not count.

**4. Restart the laptop** and touch nothing for two minutes. Then:

    test/after-install.sh

It changes nothing, except that it starts the qubes that are down, and says `ok` or `FAILED` for each point.

**5. By hand**, because a script can't tell:

- The network comes back after the lid was closed for a minute.
- A page opens in a qube behind `fw-net`, and in one behind the Tor qube, where https://check.torproject.org says so.
- A USB stick shows up in `core-usb`. A USB keyboard and mouse work.
- Qubes Update updates `debian-core` and dom0.
- What you installed of VPN, RDP, sound, printing and mail does one real job each.

**6. Write down in the release notes** which laptop, which parts, and what was not tried.
