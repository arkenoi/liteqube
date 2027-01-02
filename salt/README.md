# Liteqube with Salt

Qubes OS comes with [Salt](https://www.qubes-os.org/doc/salt/): files describe the state in which dom0 and the templates
should be, and Salt changes only what differs. This folder has such states for `1.Base` and `2.Network`. The other parts
still need `./install.sh`.

Unpack Liteqube in dom0 and run, as your normal user:

    salt/install.sh              # 1.Base
    salt/install.sh network      # 1.Base and 2.Network

`2.Network` takes over your network card and your updates, see [below](#what-2network-changes). It stops once and waits
for you, about WiFi networks, before it changes anything.

If a step fails, remove the cause and run it again. You can run it at any time: when everything is as it should be,
nothing changes. An installation made by `./install.sh` is fine too, Salt goes on from there.

Your settings come from `~/.config/liteqube.conf`, as with `./install.sh`, and your files from the `custom`
folder of each part.

### What is where

- `install.sh` copies this folder and the files of the parts to `/srv`, where Salt looks for them, and runs the steps
  one after another.
- `liteqube/base/` has the steps. 1: dom0, and the template debian-core. 2: inside debian-core. 3: the qubes, and the
  template gui-core. 4: inside gui-core. 5: the disposables for windows.
- `liteqube/network/` has those of `2.Network`. 1: inside debian-core, through your old network. 2: files and rules in
  dom0, core-net and the firewalls. 3, `handover.sls`: the network card goes to core-net, and Tor and updates start.
- `liteqube/files.jinja` turns a part's `default` and `custom` folders into states, `liteqube/qubes.jinja` does that for
  qubes, their first starts and their rules.
- `pillar/settings.sls` reads the settings. Only dom0 and the two templates get them.

To see what would change, without changing it: `sudo qubesctl state.apply liteqube.base.dom0 test=True`.

### One place for everything

Both ways of installing read the same settings, lists of packages, rules and files, so a change for one is a change for
both. The README of Liteqube has a table of these places, under "Where things are written down".

Only the order of the steps, and which qube is based on which, is written down twice. The rehearsal on GitHub compares
what both make, for every change.

### What is not Salt's own

Qubes, settings, features, rules, files, packages and services are states of Salt or of Qubes OS. These are commands:

- Making the root disk writable. It is read-only in Liteqube's templates, and Salt would write `/etc/fstab` as well.
- `1.Base/no-cpp.sh`, which builds an empty package in place of the C preprocessor.
- `1.Base/forget-qubes.sh`, which shreds the files of other qubes in the new gui-core.
- Shrinking the disks of new qubes: neither Salt nor Qubes OS can do that.
- Removing packages that nothing needs any more, and marking those to keep. Salt has no states for that.
- In `2.Network`, Qubes OS' own `qubes-fix-nm-conf.sh`, the three defaults (`qubes-prefs`), and the line in `dnf.conf`,
  because the address in it is only known when the qube with Tor is there.
- Downloads and WiFi networks, by the functions in `2.Network/shared.sh` that `./install.sh` uses too. The passwords of
  WiFi networks go to core-keys directly: what Salt knows, it copies into other qubes.

Number two to five only run for qubes that Salt has just made. Those have the feature `liteqube-new` until they are ready.

### What 2.Network changes

The states of `1.Base` only name Liteqube's own qubes and files. `2.Network` is there to replace your network, so its
step 3 changes things outside Liteqube, the same ones as `./install.sh network`:

- sys-net, sys-firewall and sys-whonix are shut down and don't start with the computer any more, core-net does. The
  network cards of sys-net are assigned to core-net, too.
- The defaults of Qubes OS: network qube for new qubes, update qube, clock qube.
- The policy for updates of templates, and for dom0 the address of its updates. Both go through Tor from then on.
- Whonix workstations move from sys-whonix to core-tor, unless you set `WHONIX_WORKSTATIONS="False"`.

It does this once, while core-net is new. If you change one of these things later, it stays as you want it. Only the
address of Tor in dom0's `dnf.conf` is checked each time. `2.Network/uninstall.sh` goes back.

### Good to know

- Salt puts Liteqube's version of each file back. Keep your own version in the part's `custom`, then Salt uses that.
- Apart from the above, nothing in here changes your other qubes, the defaults of Qubes OS, its repositories in dom0, or
  your policies.
- Your own Salt states stay out of it: `install.sh` applies one file of states at a time and never the "highstate",
  and none of Liteqube's states is added to yours. Only its settings are switched on, for Liteqube's own qubes.
- For step 2 and 4 Qubes OS copies all of `/srv` into a disposable, yours too. So keep passwords out of there.
- The memory of a qube is set when it is made. Later on it is yours. Its other settings return to Liteqube's.
- Salt adds rules to `/etc/qubes/policy.d/40-config-liteqube.policy`, but never changes or removes one, except
  `liteqube.TorSetAP` when you switch `USE_MIRAGE_TOR`. If it adds one to an existing installation, it lists it at the
  end, in a notification too.
- A `custom.sh` in a `custom` folder is not run.
- For a new release of Liteqube, run `./upgrade.sh` as before.
- To remove Liteqube: `sudo qubesctl top.disable liteqube.settings pillar=True`, the `uninstall.sh` of the
  parts, `2.Network` first, and `sudo rm -rf /srv/salt/liteqube /srv/pillar/liteqube`.
