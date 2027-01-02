# Tests

| What | Where it runs | How long |
|---|---|---|
| `test/check-files.sh`: scripts can be parsed, the lists of files to install are complete | anywhere | seconds |
| `test/install/run.sh`: `install.sh` with all nine parts, and uninstalling eight of them, in a stand-in for dom0 | Linux with Docker | 15 minutes |
| `test/packages.sh`: packages for `debian-core`, made by `.lib/make-packages.py`, in the real template | Linux with Docker | 5 minutes |
| A new installation on a real laptop, below | a laptop with Qubes OS 4.3 that holds nothing you need | 20 minutes for the first three parts, then the checks by hand |

GitHub runs the first three for every pull request, and once a week, because an update of Debian or of the Qubes template
can break the installation too.

## What test/install/run.sh does

It installs Liteqube on a computer without Qubes OS:

- `template.sh` fetches the `debian-13-minimal` template that Qubes OS offers today and makes a Docker image of it.
- `prepare-dom0.sh` makes a Fedora container look like dom0 after a fresh installation of Qubes OS, with `sys-net`,
  `sys-whonix`, `personal` and so on.
- The installers run in that container as they are. `dom0-commands` stands in for `qvm-start`, `qrexec-client` and the
  other commands of dom0. Each qube is a container too, and commands sent to a qube really run there.
- `install-parts.sh` uses the `install.sh` at the top as you would. It lets 3.USB break off once, to see that
  `install.sh` stops, refuses to go on, and installs it after its `uninstall.sh` has run, and that
  `install.sh` can undo it by itself.
- `check.sh` looks at `debian-core` after each part.
- `uninstall-parts.sh` removes parts 3 to 9 again, and then 2.Network, and checks that each takes only its own files, packages
  and rules along.

**Real:** the installers, the template, all packages, the files that are pushed, the order of the steps.

**Not there:** Xen, services that run, the network between the qubes, Tor, hardware, the shrinking of disks, dom0's own
packages, the unikernels. A rehearsal that passes says that the installers get to their end and leave a sound
`debian-core`. It does not say that Liteqube works.

`run.sh --salt` does this for `1.Base` and Qubes' Salt instead. `salt-images.sh` fetches the Salt packages of Qubes OS,
and `prepare-salt.sh` puts a stand-in for the library between them and dom0's qubes there (the folder `salt`).
`salt-parts.sh` then installs `1.Base` with `install.sh`, lets Salt run on top of it, removes it, and installs it with
Salt. It compares the files, packages, qubes and rules. At the end Salt runs once more, and must not change anything.

When an installer stops, the last lines show the commands that led there. To look around in what is left:

    docker exec -it lq-dom0 su - user          # dom0: qvm-ls and the like are not complete, /qubes has the properties
    docker exec -it lq-debian-core bash        # a qube, if it is running

## What test/packages.sh does

It makes the packages, and installs them in a container of the `debian-13-minimal` template. It checks that every file
arrives with its owner and mode, that an update replaces programs but keeps a setting that you changed, and that
nothing is left after the packages are removed. Nothing in Liteqube uses these packages yet.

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

**3. Install** all parts in one go, and keep what they print:

    cd ~/liteqube
    ./install.sh base network usb vpn storage rdp audio print mail 2>&1 | tee ~/install.log

It has to end with `DONE. INSTALLED:` and the names of all these parts. If it stops, note the last lines, fix the fault
in the repository, and begin again with step 1. A run that was repaired by hand does not count.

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
