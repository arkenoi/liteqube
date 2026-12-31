# Tests

| What | Where it runs | How long |
|---|---|---|
| `test/check-files.sh`: scripts can be parsed, the lists of files to install are complete | anywhere | seconds |
| `test/install/run.sh`: `install.sh` with all nine parts, in a stand-in for dom0 | Linux with Docker | 10 minutes |

GitHub runs both for every pull request, and once a week, because an update of Debian or of the Qubes template can break
the installation too.

## What test/install/run.sh does

It installs Liteqube on a computer without Qubes OS:

- `template.sh` fetches the `debian-13-minimal` template that Qubes OS offers today and makes a Docker image of it.
- `prepare-dom0.sh` makes a Fedora container look like dom0 after a fresh installation of Qubes OS, with `sys-net`,
  `sys-whonix`, `personal` and so on.
- The installers run in that container as they are. `dom0-commands` stands in for `qvm-start`, `qrexec-client` and the
  other commands of dom0. Each qube is a container too, and commands sent to a qube really run there.
- `install-parts.sh` uses the `install.sh` at the top as you would. It lets 3.USB break off once, to see that
  `install.sh` stops, refuses to go on, and installs it after its `uninstall.sh` has run.
- `check.sh` looks at `debian-core` after each part.

**Real:** the installers, the template, all packages, the files that are pushed, the order of the steps.

**Not there:** Xen, services that run, the network between the qubes, Tor, hardware, the shrinking of disks, dom0's own
packages, the unikernels. A rehearsal that passes says that the installers get to their end and leave a sound
`debian-core`. It does not say that Liteqube works.

When an installer stops, the last lines show the commands that led there. To look around in what is left:

    docker exec -it lq-dom0 su - user          # dom0: qvm-ls and the like are not complete, /qubes has the properties
    docker exec -it lq-debian-core bash        # a qube, if it is running
