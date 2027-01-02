# Liteqube puts Qubes OS on a diet

Copyright (C) 2017-2023 Alex Barinov 2023-2025 Alex Smirnoff
 
This program is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.
 
This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
 
You should have received a copy of the GNU General Public License along with this program.  If not, see [here](https://www.gnu.org/licenses/).

*TL;DR*: more minimal than "normal minimal" debian templates, lightweight service qubes (net, tor, usb, possibly audio), readonly root, 
fllesystem control, the rest is optional. Also you may reduce networking qube further if your network is wired-only.
If you have USB audio, install 7.Audio also, but it was significantly less tested.
Downsides: you will lose most of the fancy widgets, including the volume control and network icon. I will do my best to bring it back soon.

Unpack to dom0 and run `./install.sh base network usb`. If a part fails, `install.sh` offers to undo it, so that you can retry,
maybe you need to restart your firewall vm to restore network connectivity.

Liteqube was created by Alex Barinov in 2017 to run Qubes on a rather low-spec GPD Win 2 (Core m3-7Y30, 8Gb RAM). Taking 2Gb of RAM to run dom0 and fully torified set of services, it allowed me to use a device with 8GB of RAM quite comfortably.
However, shortly after, apparently, Alex lost interest to the project so I took over at this point.

8 years further down the road, Liteqube grew wider but not fatter and still pursues the original goals:
 1. Low memory consumption; 1Gb of RAM required to run network, firewall, tor and usb qubes
 2. Services isolation: every service gets a separate qube to minimise damage from potential exploits; to the extent what default Qubes installation cannot offer due to heavy resource consumption of the default system qubes.
 3. Stateless disposable qubes for most of the services interacting with outside world
 4. Easy on ssd: most qubes run with read-only root fs, most volatile folders are kept on tmpfs
 5. Minimal modifications to dom0: Litequbes is generally self-contained, the only requirement is to have several rpc policies for vm-to-vm communications and vm-to-dom0 notifications

To illustrate Liteqube impact on Qubes resource consumption, here is boot time and memory usage of a torified out-of-the-box Qubes 4.1-rc3 install on OneMix 4 (Core i5-1130G7, 16Gb RAM):

    > systemd-analyze
    Startup finished in 6.039s (firmware) + 6.691s (loader) + 8.200s (kernel) + 19.703s (initrd) + 45.331s (userspace) = 1min 25.966s
    graphical.target reached after 45.228s in userspace
    
    > xentop -bfi 1
            NAME     MEM(k) MEM(%)  MAXMEM(k) MAXMEM(%) VCPUS   VBD_RD   VBD_WR  VBD_RSECT  VBD_WSECT
        Domain-0    4177920   25.3    4195328      25.4     4        0        0          0          0
    sys-firewall    4079680   24.7    4097024      24.8     2     5932      964     558692      96832
         sys-net     393260    2.4     410624       2.5     2    14359     6426    1191636     211592
      sys-net-dm     147456    0.9     148480       0.9     1      180        0      34106          0
         sys-usb     290860    1.8     308224       1.9     2    25147     9662    1883740     380312
      sys-usb-dm     147456    0.9     148480       0.9     1      180        0      34106          0
      sys-whonix    4079680   24.7    4097024      24.8     2     6918     1168     620324      69968

Here is the same install with Liteqube taking over network, firewall, tor and usb qubes:

    > systemd-analyze
    Startup finished in 6.148s (firmware) + 8.208s (loader) + 8.226s (kernel) + 17.339s (initrd) + 19.660s (userspace) = 59.583s
    graphical.target reached after 19.636s in userspace
    
    > xentop -bfi 1
           NAME     MEM(k) MEM(%)  MAXMEM(k) MAXMEM(%) VCPUS   VBD_RD   VBD_WR  VBD_RSECT  VBD_WSECT
       Domain-0    4177920   25.3    4195328      25.4     4        0        0          0          0
         fw-net     131136    0.8     132096       0.8     1    10426       53     736694       4672
       core-net     180268    1.1     197632       1.2     1    27959       56    2064342       4856
    core-net-dm     147456    0.9     148480       0.9     1      181        0      34114          0
       core-usb     163884    1.0     181248       1.1     1     8076       53     570918       4672
    core-usb-dm     147456    0.9     148480       0.9     1      181        0      34114          0
       core-tor     147520    0.9     148480       0.9     1    40586       31    3365078        368

You can see significantly reduced memory consumption, boot time and amount of disk writes.

Here is how this level of efficiency is achieved:
 - Minimised Debian template is used to run the service qubes, spinned off from debian-13-minimal. It does not have a single package installed that's not required for the setup to work. Base system takes around 800Mb of disk space, it then goes up as additional services (e.g. tor, network-manager) are installed.
 - Most services run in disposable qubes ensuring these qubes are completely stateless. Notable exceptions are tor qube that needs to update guard nodes, and mail-receiving qube that needs to keep what's received in case power fails, Qubes OS crashes, or any other disaster occurs.
 - To initialise disposable qubes based on single template, a qube templating & boot-time check mechanism is used, inspired by vm-boot-protect project.
 - Qubes that don't need xorg for operation (most of them, really) run headless. A custom split-xorg setup is used in case you need an emergency shell.
 - Valuable stuff (files, passwords, ssh and gpg keys) are stored in a separate offline qube that provides key material to qubes that need it.
 - Existing Qubes install (both dom0 and user qubes) remains untouched. Liteqube will install a few packages to dom0 (if not installed already): qubes-template-debian-13-minimal, parted and gdisk, zenity and dialog, . The first three can be removed after the installation completes. Some rpc scripts and policies will be installed into `/etc/qubes-rpc`, all named `liteqube.xxx` so auditing them is easy. Some optional but helpful scripts will be put into `~/bin` folder with `lq-xxx` naming pattern.

### How to install:
 1. Download liteqube-0.98.tar.gz [here:](https://github.com/arkenoi/liteqube/releases/tag/0.98).
 2. Transfer it to dom0 and unpack to a folder of your choice.
 3. To change settings, copy `liteqube.conf.example` to `~/.config/liteqube.conf` in dom0 and edit it. It lists the usual ones. Any other setting at the top of an `install.sh`, or in a `settings-installer.sh`, can go there too. The file is yours: a new release does not touch it, and `upgrade.sh` and the uninstallers read it as well.
 4. Run `./install.sh`. It asks which components you want, adds the ones they need, and checks all of them before it changes anything. `./install.sh --check` only checks. You can run it again later to add components. The `install.sh` scripts in the folders still work on their own, if you prefer to go step by step.
 5. To remove components, run `./remove.sh`. It tells you which qubes will be deleted before it changes anything, and refuses to remove a component that another one still needs. `./remove.sh all` removes Liteqube. The `uninstall.sh` scripts in the folders still work on their own; run them in the reverse order, with base last.
 6. All components have `custom` folder that allows you to automate installation customisation. There is a `README.md` file is these folders helping you to create a custom install overlay.

`1.Base` can also be installed with Salt, the configuration management of Qubes OS: see [salt/README.md](salt/README.md). The other parts follow.

### How to upgrade an existing install:
Do not re-run the `install.sh` scripts over a working install: they reset policies and settings and overwrite keys with placeholders. Use `upgrade.sh` from the new release instead. It needs Qubes OS 4.3 or 4.4, a Debian 13 `debian-core` in an LVM thin or reflink pool, and `qubes-policy-lint` in dom0.

Your installed system is the only reference: the upgrade detects what is installed from it, compares it with the new release, and the rollback returns to it. No earlier release is needed.

 1. Unpack the new release in dom0.
 2. Make a backup of the qubes you care about. `upgrade.sh` has its own rollback, but a backup does not depend on it.
 3. Run `./upgrade.sh --check`. It prints what it detected (components, firewall type, WiFi or wired, VPN type, iSCSI, smartcard, torified apt sources) and every file, package, policy rule and feature it would change. It saves every file it would replace, and every configuration file it keeps, as a diff in `~/.liteqube-upgrade/check.diff`. It starts `debian-core` to read it, then shuts it down, and writes nothing. If the detection is wrong, or a replacement in the diff would lose a change you want to keep, stop here.
 4. Run `./upgrade.sh`. It saves the rollback point, shows the same list again and asks before changing anything.
 5. Before you reboot, run `./upgrade.sh --try-usb` in a terminal. It restarts `core-usb` from the upgraded template. If `core-usb` does not start, or you do not press Enter within 90 seconds (because your USB keyboard stopped working), it rolls the upgrade back by itself and restarts `core-usb` again. Restarting `core-usb` drops every USB device, so it refuses to run while other qubes use one: unmount and detach them first.
 6. Restart the other Liteqube qubes one by one (network qubes last), or reboot, and check that everything works.
 7. Run `./upgrade.sh --finalize` to keep the upgrade, or `./upgrade.sh --rollback` to undo it.

How files are chosen. The upgrade compares what is installed now with the new release, for every file an installed component's `permissions` files list for `debian-core`, for its dom0 RPC handlers (`/etc/qubes-rpc/liteqube.*`), and for its `~/bin` scripts. In dom0 it writes nothing else, apart from the Tor unikernel image described below.
 - A file that is missing, or differs in content, owner or mode, gets the release's version. That includes changes you made by hand or deployed from a branch: merge them into the release first, or check the diff.
 - Configuration you may have tuned is written only when it is missing, and never changed once it exists: apt sources, `/etc/protect/settings.debian-core`, usbguard's `rules.conf` and `usbguard-daemon.conf`, `redsocks.conf`, `dnscrypt-proxy.toml`, `liteqube-sound.conf`, the `suspend-module-blacklist` files, and the dotfiles of `root` and of `template.ALL`. When yours differs from the release default, the plan lists it and the diff shows both.
 - Existing directories, and paths that are a different type than in the release, are left as they are.
 - Installation data is never written: checksums of your secrets, mail accounts, the policy stub.

What else the upgrade changes:
 - **Liteqube's own packages:** the files in `debian-core` become Debian packages (`liteqube-base`, `liteqube-network` and so on, one for each component), so that Debian knows which files are Liteqube's. They hold the same files that the plan shows. The plan names them, with any package they need. They also delete files that an older release installed and this one no longer has; the plan names those, too.
 - **Packages:** the ones a component needs that are missing in `debian-core`, installed only if apt can do it without removing any package. Changed configuration files keep your version.
 - **Policy:** only `/etc/qubes/policy.d/40-config-liteqube.policy`. A Liteqube rule is added only when no policy line anywhere can decide its service yet: rules in any policy file or in files they include, and `!include-service` lines, all count. A rule for every service (`*`) counts when it can be about the same qube, so Fata Morgana's rules for its own qubes don't. So nothing you restricted elsewhere is overridden, and the upgrade ends with a list of the rules it did not add, for you to add by hand. Known-bad rules from older releases and duplicates that can never match are removed. A rule whose action you changed is kept and listed. The file is replaced only if `qubes-policy-lint` accepts it.
 - **Features:** `servicevm` and `expert-mode` on Liteqube's qubes.
 - **Downloaded components:** the installers download two things, pinned by sha256, that the release does not ship. The upgrade does the `debian-core` half of both, with the settings in this release's installers:
   - with smartcard support, 3.USB's extra p11-kit server build (`PKCS11_EXTRA_SERVER_VERSION`), unpacked into `/opt/liteqube/p11-kit-<version>` when it is missing;
   - with torified apt sources and `WHONIX_WORKSTATIONS="True"` in `2.Network/install.sh`, onion-grater: its three files, the Python packages it needs, and its system user. It then runs in `core-tor` as a filtered control port that every qube attached to `core-tor` can use. A changed `/etc/onion-grater.d/30_whonix-default.yml` is kept and listed, as configuration is. To leave onion-grater out, set `WHONIX_WORKSTATIONS="False"` in `2.Network/install.sh` of the new release before you run the upgrade.

   The files come from the installers' download cache in the release (`3.USB/files/p11-kit`, `2.Network/files/onion-grater`, `2.Network/files/qubes-tor-<release>.xen`) when they are there; without network, put them there by hand. Otherwise the upgrade downloads them through `core-update`, https only, after it saves the rollback point and before it shows the plan; if `core-update` was down, it is started for that (with the network qubes it needs) and shut down again. `--check` downloads nothing: it lists what would be fetched, with the rest of the plan. A file whose sha256 is not the pinned one is never used, and leaves that component out with a note. The upgrade does not move Whonix workstations from `sys-whonix` to `core-tor`, or update the p11-kit module in smartcard client templates: the plan prints the `qvm-prefs` commands for the workstations, and the old client module keeps working.
 - **Tor unikernel image:** only if the experimental Tor unikernel is installed already (dom0 kernel `mirage-tor`, used by `core-tor-u`). Its image, `/var/lib/qubes/vm-kernels/mirage-tor/vmlinuz`, is replaced when it differs from the build that `MIRAGE_TOR_SHA256` in `2.Network/install.sh` pins. The new image is the release's `2.Network/files/qubes-tor.xen` when that file exists; it must be a Solo5/Xen image with the pinned sha256. Otherwise it is `qubes-tor.xen` of the [qubes-mirage-tor](https://github.com/arkenoi/qubes-mirage-tor/releases) release that `MIRAGE_TOR_RELEASE` names, kept as `2.Network/files/qubes-tor-<release>.xen` and downloaded like the components above when it is not there. An installed build of your own is replaced too, unless you put it at `2.Network/files/qubes-tor.xen` and set `MIRAGE_TOR_SHA256` to its sha256. The plan shows both sha256 sums, also with `--check` when the image is still to download. The upgrade never installs the unikernel. `core-tor-u` runs the new image only after a restart; when it is `fw-tor`'s netvm, shut down `fw-tor` first.
 - **Firewall image:** only if mirage-firewall is installed (dom0 kernel `mirage-firewall`, used by `fw-net`). Its image is replaced when it differs from the build that `MIRAGE_SHA256` in `2.Network/install.sh` pins, a build of your own too: to keep that, set `MIRAGE_SHA256` to its sha256. The plan shows both sums. `fw-net` is not restarted: it runs the new image after you reboot. `--rollback` brings the old image back, and needs no network for it. Do this before you upgrade Qubes 4.3 to 4.4 in place, because the official firewall image 0.9.5 stops at once on 4.4.

What it never touches:
 - qube settings, global settings, other templates (memory and virtualization mode that differ from the release's defaults are only reported);
 - keys, passwords, WiFi secrets, mail accounts;
 - policy files other than Liteqube's own, and lines in it that are not Liteqube's rules;
 - files that an older release installed and this one no longer has: they stay where they are.

The rollback point:
 - **debian-core:** cloned into a halted qube, `lq-rollback-debian-core`. It is tagged `liteqube-rollback`, cannot be started, and is excluded from updates and backups.
 - **dom0:** the RPC handlers, the Tor unikernel image, `~/bin` scripts, policy file and features the plan touches are recorded before and after the upgrade.
 - **Rollback:** copies `debian-core` back from the holder and reverts only what the upgrade changed. Anything you changed again afterwards is reported and left alone. Template updates installed since the upgrade are undone too. The service qubes run the restored template from their next start. If a qube reports quarantined files after that, look in its `/rw/QUARANTINE`: nothing there is deleted.
 - **Interrupted runs:** if the upgrade or the rollback stops halfway, `./upgrade.sh --rollback` finishes the job; it is safe to run again. If the upgrade died without recording its result (power loss), the rollback works from the plan instead: it reverts only what still holds exactly what the upgrade writes, and lists anything else as a conflict.
 - **Before it starts:** the upgrade refuses a `debian-core` left dirty by a crash (start it and shut it down cleanly first), and a pool without room for two copies of `debian-core`.
 - **Finalize:** deletes the holder. The records (plan, diff, logs, saved dom0 files) stay in `~/.liteqube-upgrade`.

If you reboot into the upgrade and have no keyboard: in the GRUB menu press `e`, remove `rd.qubes.hide_all_usb` from the dom0 kernel line, add `qubes.skip_autostart`, and boot with Ctrl-X. Log in with a keyboard plugged directly into dom0, then run `./upgrade.sh --rollback --yes` from the new release folder.

Here is a detailed description of the installation process (if needed) and qubes installed by each of the components.

### Base
The foundation of Liteqube is debian-core qube. All service qubes are based on this template. A second one, gui-core, is a clone of it for qubes that show windows, so there are two templates to update. debian-core has a minimised package set (smaller than debian-minimal) and therefore minimal footprint and attack surface.

Liteqube uses custom qube templating service called 'liteqube-vm-template', it is heavily inspired by [vm-boot-protect](https://github.com/tasket/Qubes-VM-hardening). This service recreates specified qube configuration early at boot stage, as described in `/etc/protect` folder, and also quarantines (to `/rw/QUARANTINE`) or deletes any files not fitting the described configuration. In case of quarantine you will see a 'Files quarantined' notification during qube start. A file that only `upgrade.sh` has replaced is not reported: the qube gets the new version without a quarantine.

Most qubes based on debian-core run headless. `lq-xterm` in dom0 opens a root terminal in any of them: the shell runs in that qube (liteqube.Shell), the window in a disposable qube based on gui-core (liteqube.Terminal), and dom0 connects the two. When one ends, so does the other. Each terminal has a disposable of its own, so it takes some seconds to open; `TERMINALS_READY="1"` in `~/.config/liteqube.conf` keeps one started for the next terminal. After you change the size of the window, the shell uses it from its next prompt on. Text that you select can be copied to other qubes with Ctrl+Shift+C. core-xorg and split-xorg, which did this before, are still installed.

An installation from before gui-core gets it with `./install-gui.sh` in 1.Base, after `upgrade.sh`. Until then `lq-xterm` works as before.

To support creation of disposable qubes, a template qube called core-dvm is created. It has no function and if run it will remove any files from its private storage (therefore ensuring a blank starting point) and then immediately shut down.

core-keys qube is installed to avoid storing confidential information required by disposable qubes inside debian-core or core-dvm. Base install does not need this qube but many other components will.

A few installation notes:
 - You will get one 'debian-core: files quarantined during boot' error message and one 'core-keys: files quarantined during boot' error message. This is normal and happens when templating mechanism gets rolled out first time.
 - usbguard is initially set in permissive mode, since most modern computers rely on USB input. If you have ps/2 input devices and want more tight USB security, adjust rules.conf accordingly.

### Network
This script will create a firewall (fw-net, equivalent of sys-firewall), network qube (core-net, equivalent of sys-net), tor qube (core-tor, equivalent of whonix-gw) and a separate qube to handle system updates (core-update).

Two firewall options are offered, linux-based firewall and mirage-firewall, with mirage-firewall installed by default. fw-net shields the whole system from core-net. To torify a qube, set its net vm to core-tor (or to core-tor-u, the experimental Tor unikernel, with `USE_MIRAGE_TOR`): each qube attached there gets circuits of its own. core-update is attached there too. A second firewall in front of the Tor qube, fw-tor, is no longer created by default: qubes behind it share their circuits. See [Torified qubes](#torified-qubes-each-on-its-own-or-sharing-fw-tor) for the tradeoff, and `USE_FW_TOR` in 2.Network/install.sh to create it anyway.
However, mirage-firewall seems to be "fragile" to netvm restarts (and sometimes even access point changes), and needs to be restarted itself each time. I will probably add a watchdog to handle this.

#### Torified qubes: each on its own, or sharing fw-tor

The Tor qube tells its clients apart by their address, and keeps each client's streams on circuits of its own (core-tor's `IsolateClientAddr`; core-tor-u does the same). A qube attached to the Tor qube directly is a client of its own. fw-tor NATs every qube behind it to fw-tor's address, so the Tor qube sees all of them as one client. This is the tradeoff:

| | attached to the Tor qube directly (the default) | behind fw-tor (`USE_FW_TOR="True"`) |
|---|---|---|
| circuits | its own | shared with every other qube behind fw-tor, per destination port: two of them opening port 443 within 10 minutes can share a circuit, and its exit can link them, e.g. your logged-in qube with your anonymous one |
| SOCKS streams | isolated by qube, port and credentials | isolated by port and credentials only: qubes with no credentials, or the same ones, share circuits whatever the destination port |
| DNS name mappings | core-tor: its `.onion` names are in one table for all its clients. core-tor-u: its own names and name rate, in one table with the other clients' | core-tor: the same. core-tor-u: one set of names and one name rate for all of them |
| qvm-firewall rules | not applied (core-tor does not apply them to what it sends through Tor; core-tor-u has none) | applied by fw-tor |
| a compromised qube | talks to the Tor qube's network driver, link layer and IP stack, from its own address only (Qubes' anti-spoofing, which core-tor-u does too) | talks to fw-tor's; the Tor qube sees only the TCP and DNS fw-tor passes |
| a compromised Tor qube | is the backend of the qube's network device, and can open connections to it | reaches the qube only through fw-tor, with replies to the qube's own connections |

What fw-tor cannot shield is what it has to pass: every connection the qubes open, which the Tor qube terminates (transparently or as SOCKS), and DNS. The last row is the shield it adds, and it only matters once the Tor qube is compromised, when anonymity is lost anyway: a compromised Tor qube sees every destination and can send traffic around Tor. It still protects what is inside the qubes. That counts for more with core-tor, a Linux kernel running C tor, than with core-tor-u, a unikernel in OCaml that drops anything but TCP and DNS itself and forwards nothing between its clients. NAT adds nothing to the shield; it is what hides which qube a connection comes from, and so what joins their circuits.

core-tor drops anything a qube sends from an address other than its own, as every Qubes netvm does, and as a backstop never answers through its uplink: a forged source address cannot make it send a reply to the clearnet. (Before this release its rc.local's nft flush removed Qubes' anti-spoofing rules, so a qube attached to core-tor directly, until now only a Whonix workstation, could have done that.)

core-tor-u (qubes-mirage-tor v0.3.1, the image `MIRAGE_TOR_RELEASE` pins) gives each client at most half of each limit: connections, streams, circuits, circuit builds and queued data. Its DNS name table and its TCP stack's out-of-order total have no per-client share. It serves Whonix's SOCKS ports with core-tor's isolation flags, but not Whonix's HTTP CONNECT ports or the control port, so Whonix workstations stay on core-tor. It opens onion sites, which the torified apt sources and dom0 updates need; v0.2.0, the image pinned before, refused them. v0.1.0 had totals only, and SOCKS on 9050 only. `upgrade.sh` replaces both.

So: attach qubes that must not be linked to the Tor qube directly. Put behind fw-tor only qubes that may share circuits and want its rules or its shield. Whonix workstations always attach to core-tor directly (see below). An fw-tor from an earlier install is kept by the installer, with the qubes behind it, and `upgrade.sh --check` names them; to give one of them circuits of its own: `qvm-prefs <qube> netvm core-tor` (or `core-tor-u`). To remove fw-tor once nothing uses it: `qvm-remove fw-tor`.

Network qube core-net is disposable by default, it can be switched to normal appvm in the installation script settings. Disposable core-net makes it more secure but also means any new access points will not be saved automatically. You will need to manually add any newly added access points to either debian-core or core-keys, more on this below.

One of the security problems with disposable core-net is that your wifi passwords need to be stored in the template qube (debian-core). This makes your passwords available in many insecure qubes which are lucrative attack targets (e.g. core-usb, core-print). To mitigate this risk, 'cold' storage of access points containing passwords is used, provided by core-keys qube. This qube stores files (as well as passwords, ssh and gpg keys) and provides it to other qubes in a reasonably secure fashion. File provisioning is handled by `liteqube.SplitFile` service.

core-net uses wifi mac randomisation on a per-accesspoint basis. The randomisation is driven by 512b `secret_key` file located in `/var/lib/NetworkManager`. Note that anyone who has this key can de-anonymise your device on public wifi networks. Similarly, core-tor uses per-accesspoint list of guardian nodes, making your device de-anonimisation on public networks even harder.

core-tor also acts as clockvm, synchronising time with several onion services via [htpdate](https://github.com/iridium77/htpdate). [Sdwdate](https://www.whonix.org/wiki/Sdwdate) is not used as its approach to portability is a joke, deb package depends on full gcc toolchain and compiles the package in place. I'm not ready to keep full gcc toolchain installed just for time synchronisation, therefore htpdate is used despite sdwdate being vastly superior.

During the installation, your dom0 update source will be changed to onion Qubes OS site. I hope you don't mind.

If core net crashes or hangs on start (can happen if your network drivers require more memoty than intel's), try increasing memory allocated to 'core-net' from the default 384Mb (`NET_VM_MEMORY` in `2.Network/install.sh`) to something bigger.

### USB
This will create core-usb disposable qube and assign all sys-usb devises to it. [Usbguard](https://usbguard.github.io/) is deployed by default in permissive mode. 
To configure it more restrictively you will need to tweak `/etc/usbguard/rules.conf` in debian-core.

If USB_INPUT_DEVICES is set to True in the installation script (it is by default) then input device policy (/etc/qubes/policy.d/50-config-input.policy) will be installed, allowing dom0 input to come from USB devices. This is a security risk, you've been warned.

Smartcards are served to the qubes listed in QUBES_SMARTCARD_CLIENTS over p11-kit RPC (`liteqube.pkcs11`). p11-kit 0.25.6 changed that protocol's wire format without negotiating it ([p11-glue/p11-kit#733](https://github.com/p11-glue/p11-kit/issues/733)), so a client template whose p11-kit is newer than Debian 13's 0.25.5 (Fedora 42 and later) can log in but not sign. Until the fix is released, the installer unpacks a second p11-kit build (PKCS11_EXTRA_SERVER_VERSION, default 0.26.5 from snapshot.debian.org, sha256-checked) under `/opt/liteqube` in debian-core, and `liteqube.pkcs11` reads the protocol version byte that opens every p11-kit RPC connection and serves with the build speaking that client's dialect. Nothing changes on the client side.

Each client also sends the name of the program that opened the smartcard as the service argument, for example `liteqube.pkcs11+firefox`: at most 15 characters, letters, digits and `_.-` only. Ask prompts and the dom0 policy log show it, and policy rules can match on it, for instance to allow one program and ask for all others:

```
liteqube.pkcs11  +firefox  work  core-usb  allow target=core-usb
liteqube.pkcs11  *         work  core-usb  ask default_target=core-usb
```

Put such rules in a policy file that sorts before `40-config-liteqube.policy`, since the first matching rule wins. **This is a convenience filter, not a security boundary.** The name is reported by the client qube, and any process there can claim any name, so a rule on it guards against accidents and unwanted prompts, not against a compromised qube. Programs that must not reach the smartcard belong in qubes that have no access to it. SMARTCARD_MODCONFIG in the installer can add `enable-in:` or `disable-in:` to the client module so that other programs never contact core-usb at all; that is decided inside the client qube as well.

### VPN
The intent is to create a fire-and-forget qube that connects to VPN server once started and routes and acts as netvm for any connected qubes, routing all traffic through VPN. There are 3 vpn types currently supported:
1. OpenVpn. Only password authentication is currently supported.
2. Redirection of tcp traffic through SSH connection; local dns is used. Only ssh key authentication is currently supported.
3. Redirection of tcp traffic through SSH connection; dns-over-http (DoH) is used for dns lookups. Only ssh key authentication is currently supported.

Traffic of connected qubes leaves core-vpn through the VPN only; while it is down they have no network. The one exception is the plain ssh type, which looks names up outside of the tunnel while it is connected: use ssh-dns to avoid that.

You can initiate a connection on qube start (look at settings-qube.sh) and switch to another connection on the fly (look at lq-vpn command installed to dom0). Have a look at 'lq-addkey' command if you need to add keys to keys qube (core-keys) after installation. 

#### WireGuard unikernel
WireGuard is the fourth way, in a qube of its own, and off by default. With `VPN_WG="True"` in `~/.config/liteqube.conf`, the installer creates `core-vpn-u`, which runs qubes-mirage-vpn: qubes-mirage-firewall with a WireGuard tunnel as its only way out. It has 64 MB of memory, no Linux and no disk. It is experimental: its WireGuard is a new implementation that nobody else has reviewed.

To install it, put `qubes-vpn.xen` of [qubes-mirage-vpn](https://github.com/arkenoi/qubes-mirage-vpn/releases)'s release v0.1.0 into `4.VPN/files.wg` (it must have the sha256 in `VPN_WG_SHA256`) and your WireGuard configuration files at `4.VPN/files.wg/<name>.conf`, and install the VPN part with `./install.sh vpn`. If `core-vpn` is installed already, run `./install.sh` in `4.VPN` instead: it adds `core-vpn-u` beside it. The files go to `core-keys`, which gives them to `core-vpn-u` when it connects, and are recorded in `debian-core` by their checksums as other keys are. Then attach a qube with `qvm-prefs <qube> netvm core-vpn-u`.

 - `lq-vpn wg <name>` connects, or changes to another profile. `VPN_WG_PROFILE` names one to connect to at every start.
 - `lq-vpn wg-status` shows the tunnel's state, its last handshake and what was dropped. `lq-vpn wg-disconnect` closes the tunnel.
 - `lq-addkey file core-vpn-u <qube>:<path>/<name>.conf` adds a profile later.

What to know about it:
 - **It fails closed.** Without a tunnel (no profile, server gone, wrong key, disconnected) everything the qubes behind it send is dropped, DNS included. What does leave `core-vpn-u` outside the tunnel is WireGuard itself, and DNS questions for the server's name when `Endpoint` is a name; use an address there to have none.
 - DNS goes to the `DNS` servers of the profile, through the tunnel. A profile without `DNS` gives the qubes no name resolution.
 - The profile has one `[Peer]`. Packets to addresses outside its `AllowedIPs` are dropped, not sent around the tunnel. There is no IPv6 for the qubes. `PostUp` and the like are ignored.
 - The qubes' own `qvm-firewall` rules are applied, as in mirage-firewall.
 - `core-vpn-u`'s own rules are applied by `fw-net`. To have a second lock, allow it the server only: `qvm-firewall core-vpn-u reset`, then `qvm-firewall core-vpn-u add --before 0 accept dsthost=<server> proto=udp dstports=<port>`, and `qvm-firewall core-vpn-u del --rule-no 1`, which deletes the rule that accepts the rest. The endpoint must be an address then.
 - After uninstalling, the qubes that were behind it have no netvm, not the default one.

Uninstalling the VPN part doesn't delete your profiles and the private keys in them, because they may be the only copies. They stay in `core-keys`, in `/home/user/core-vpn-u`, and those for OpenVPN in `/home/user/core-vpn`. To delete the first, run this in dom0:

    qvm-run --no-gui -u root core-keys "chattr -R -i /home/user/core-vpn-u ; rm -r /home/user/core-vpn-u"
    qvm-run --no-gui -u root debian-core "rm -r /etc/protect/checksum.core-keys/home/user/core-vpn-u"
    qvm-shutdown --wait debian-core

SSH keys stay in `/home/user/.ssh` of `core-keys`. Other parts, such as RDP, may use the same ones.

### Storage
This creates a set of qubes that provide secure and transparent access to encrypted storage devices like usb sticks. The approach is based on 3 layers, separating device access, decryption and working with decrypted filesystem:
 1. Storage device qubes, either usb qube for external devices or disposable network-connected qube fo online storage.
 2. Disposable qube (core-decrypt) that accesses encrypted device, gets decryption password from core-keys qube and decrypts. Currently only luks/luks2 encryption is supported.
 3. Disposable qube that mounts decrypted filesystem and lets you work with the files. This qube is *not* created during install as you likely want it to be based on a more functional template than debian-core,

In addition, core-iscsi qube can be created, allowing to use NAS for data storage in a secure fashion, including support for secure online backups. Uninstalling doesn't delete your iSCSI settings, which may contain a password: they stay in `/home/user/core-iscsi` of `core-keys`.

### RDP
Disposable VM to run remote desktop sessions. RDP (full support, including sound) and VNC (experimental) are currently supported. Passwords are obtained from core-keys.

With `vnc-ssh` and `rdp-ssh`, the first connection to an SSH server opens a window in dom0. It shows the fingerprint of the server's key and asks whether it is the right server. On the server, `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` prints the fingerprint for comparison (or `ecdsa` or `rsa`, if it has no such key). core-keys remembers a yes in `/home/user/known-servers`, one server in a line. The qube that connects can't change this list. A server whose key has changed is not connected until you remove its line, for example with `qvm-run --no-gui core-keys 'sed -i "/^ssh example.org:22 /d" known-servers'` in dom0; the window about the changed key shows this command for the server.

RDP servers are checked in the same way, by their certificate. On Windows, this command prints its fingerprint when run as administrator: `Get-ChildItem 'Cert:\LocalMachine\Remote Desktop' | ForEach-Object { $_.GetCertHashString('SHA256') }`. Windows makes itself a new certificate every six months. Servers that offer only the old RDP encryption, without a certificate, are refused.

### Audio
This creates audio qube called core-sound, that can then be set as audiovm for other qubes.  It generally follows Qubes approach to audio service provisioning, except using tiny custom shell script to run `pacat-simple-vchan` for each qube requiring sound service instead of default monstrous python script with runtime x.org dependency. `lq-volume` script is provided in dom0 to fine-tune the volume.
core-sound runs PipeWire (with WirePlumber and pipewire-pulse) inside the systemd user instance of `user`, kept alive by the `liteqube-pipewire` system service; `pacat-simple-vchan` connects through pipewire-pulse and the volume scripts use `wpctl`. If your sound hardware needs firmware (Intel SOF on recent laptops, for example), list the package in `AUDIO_FIRMWARE_PACKAGES` in `~/.config/liteqube.conf`.

### Print
Creates printing qube called core-print. This qube has two modes of operation, with and without preview of file to be printed:
 - Without preview, any pdf file sent via qvm-copy will be automatically sent to default printer. Nice for small home printers that don't really have printing options.
 - With preview enabled, any file sent to print qube will be opened in pdf previewer (zathura-pdf-poppler by default), you can then print it from there to any installed printer and with any options.
In addition to creating core-print qube, setup script can create "Qubes Printer" for selected qubes, that is based on cups-pdf. You can then print to this printer, and resulting pdf will be sent to core-print automatically. In case you don't enable print file preview, this creates almost seamless printing experience with printer shared across multiple qubes.

### Mail
Liteqube mail setup assumes you have offline qube with mail reader (e.g. Thunderbird) that uses two separate qubes, core-getmail and core-sendmail to receive and sent mail; getmail and msmtp are used for this. Installer will create needed configs for you, and you can tweak those later if desired. Getmail configs are in core-getmail qube in `/home/user/getmail` dir; with one dir per account and `getmailrc`config file in each folder. Received mail stays on the server, and getmail remembers which messages it has fetched. To delete mail from the server once it is fetched, set `delete = True` in `getmailrc`. Msmtp config is located in `/etc/protect/template.core-sendmail/home/user/.msmtprc.`in debian-core qube.

core-getmail accepts only the `getmailrc` files it had when they were last allowed, so that somebody who breaks in through a mail can't redirect your mail for good. To change one, run `chattr -i getmailrc` as root in core-getmail and edit it. Then run `lq-pin-getmailrc` in dom0 while core-getmail is still running, and shut down debian-core. The installer does this once for every account; on an older installation, run `lq-pin-getmailrc` yourself.

Since some mail readers (e.g. Thunderbird) cannot use command line to receive and send mail, a small adapter is created, that emulates pop3 and smtp server on ports 1110 and 1025 respectively. The adapter is put into `/home/user/.mail` folder in your mail qube. To use it, run Thunderbird through it (`~/.mail/lq-mailer thunderbird`) and create an account that receives mail via pop3 on localhost:1110 (you can use any username and password) and sends mail through localhost:1025 {Connection security: None, Authentication method: No authentication}.

Claws Mail works the same way (`~/.mail/lq-mailer claws-mail`), with the same account settings; when it asks for a password, type anything. Give it more time: it stops waiting after 60 seconds, which is short when a mail qube has to start first and you have to answer its question for a password. It then says that the mail wasn't sent although it may still go out. Set Configuration > Preferences > Other > Miscellaneous > Socket I/O timeout to 130 seconds.

To automatically check mail every 30 minutes (configurable), a systemd user service can be created in dom0.

Liteqube mail support also includes a replacement for split-gpg pre-configured to work with core-keys.

### Widgets
Tray icons for WiFi, Tor, VPN and sound, in dom0's panel. An icon is grey until its qube has answered, and has a line across when it is not connected or switched off. Where both core-tor and core-tor-u exist, Tor's icon shows the one with the better connection. The WiFi icon shows the signal strength, Tor's fills up while it connects.

Rest the pointer on an icon to see the state. Click it for what can be done: choose among the saved WiFi networks, switch WiFi off, connect the WireGuard unikernel, set the volume. The mouse wheel over the sound icon changes the volume, the middle button mutes. Escape, a second click or a click elsewhere closes the menu. The menus have the font of dom0's desktop; if you change that one, run `install.sh` in `10.Widgets` again. The colours in `lq-tray.conf` are for a light panel.

The program is `lq-tray`. It gets the same liteqube.Signal* calls that the dom0 notifications come from. Its source is in `10.Widgets/lq-tray`, and `src/main.rs` begins with a guide to it. It depends on two libraries: x11rb for the X server and ab_glyph for the letters. `install.sh` downloads the program and checks that it is the file that `lq-tray.sha256` names; `lq-tray/build.sh` builds the same file on any computer. The settings are in `/etc/liteqube/lq-tray.conf` in dom0.

### Templating mechanism
This is the key service allowing Liteqube to run different disposable qubes off the same template. It runs very early on boot and checks private partition to ensure it contains only the files needed. Any file not fitting the configuration is put into quarantine or deleted. If a file can't be quarantined, or the check fails in another way, you will see a 'Boot check had errors' notification. If the private disk is damaged, full or can't be cleaned, the qube starts without it, with only Liteqube's own files in `/rw`. The disk is then `/dev/xvdb.unsafe` in the qube: repair it with `fsck.ext4 /dev/xvdb.unsafe` or mount it to make room, then restart the qube.
The critical 'Files quarantined' notification is only about files from this start. While older files are still in quarantine, each start shows a plain 'Quarantine is not empty' message instead. After you have looked at them, empty it as root in the qube: `chattr -R -i /rw/QUARANTINE ; rm -rf /rw/QUARANTINE`.

Setup is driven by `/etc/protect` folder that has 4 components:
 - Main script `vm-boot-protect.sh`, and per-vm `settings.<vm name>` is where you can set global or vm-specific settings. Main script is reasonably well-documented.
 - File dispatcher: `template.ALL` and `template.<qube name>` hold files that shall be present in `/rw` folder. Permissions and content of the files/folders will be set exactly as in `/etc/protect` folder. Qube-specific files take precedence over `template.ALL` files.
 - File checker: `checksum.ALL` and `checksum.<vm name>` hold checksums of the files that shall be present in `/rw` folder but cannot be held in debian-core for confidentiality reasons. Permissions of the files/folders will be set exactly as in `/etc/protect` folder. Each checksum file contains 2 lines, sha256 and sha512 checksum. Vm-specific files take precedence over `checksum.ALL` files.
 - In case you need to ignore a file, it shall be put into `whitelist.<vm name>`. To ignore all files or all dirs in a certain dir, put `.any_file` or `.any_dir` file into a dir.

**What it protects from, and what it doesn't**

The boot check takes away the easy ways to stay in a qube across restarts, such as a changed `rc.local`. That matters for the qubes that keep their private disk: core-keys, core-tor, core-getmail, and core-net if you made it a normal appvm. A disposable qube loses its disk anyway; there the mechanism only delivers the files.

It does not:
 - check what is inside the files that `whitelist` allows
 - stop somebody who comes back through the same hole, or what they do while the qube runs
 - protect debian-core or dom0

So if you think that somebody broke into a qube, don't rely on it: delete the qube, run the installer of that part again, and change the passwords and keys the qube could use.

### Liteqube RPC API

**Notification**

In dom0,

- liteqube.Message: shows the argument as a notification titled with the calling qube's name and carrying the qube's label icon, like stock Qubes notifications (timeout 2000 ms). An underscore in the argument stands for a space; qrexec has already turned every character other than letters, digits and `_.+-` into one.
- liteqube.Error: the same as a critical notification (timeout 5000 ms)

The liteqube.Signal* services below show their messages through liteqube.Message too.

**Keys and password storage in core-keys**

Since Liteqube 0.93, core-keys supports providing files, passwords, ssh and gpg keys (collectively called key material) to other qubes on request. You can use `lq-addkey` command in dom0 to put key material into core-keys qube. This script provides instructions on how to retrieve key material in the qube that needs to use it.
Here are some details on the underlying setup in case you want to do some customisations:

- liteqube.SplitFile: In core-keys, you need to save a file under `/home/user/<qube name>/<filename>`, this file can then be requested only by that qube through `liteqube.SplitFile` service. Don't forget that this file needs to be added to `/etc/protect` dir (either as checksum or whitelist) otherwise it will be quarantined during the next core-keys start.
- liteqube.SplitPassword: `/home/user` dir contains `password-<qube name>` scripts, receiving token (e.g. username) as command line option and printing password to stdout. It is called by `liteqube.SplitPassword` service that can be used by other qubes for password provisioning. If there is no password present in core-keys, a it will call `liteqube.SplitPassword` in dom0, you will then be prompted for password and also prompted if it shall be saved into core-keys.
- liteqube.SplitSSH: this is based on ability of ssh to use ssh-agent over a socket that can be passed from a different qube. You store your ssh keys in core-keys in `/home/user/.ssh` as you would do normally. In a qube that needs to use these keys you should start `liteqube-split-ssh.socket` and you should *not* start local ssh-agent.

**xorg**

liteqube.Shell is the inner end of a terminal and liteqube.Terminal its window. dom0 calls both (`lq-xterm`); no policy rule allows them to another qube.

liteqube.SplitXorg simply exposes xorg socket on the traget qube (core-xorg) via qubes rpc connection.

**Network**

liteqube-wifi-monitor-state service runs in core-net on timer every 10 seconds. It checks wifi connection status, signal strength and access point name.
Within this service, several status updates are signaled to dom0 via liteqube.SignalWifi rpc call:

- EN-0 , WiFi disabled
- EN-1 , WiFi enabled
- ST-0 , WiFi disconnected 
- ST-30, WiFi connecting
- ST-100, WiFi connected
- SI-<1-100>, signal strength
- AP-<SSID> access point name

Now dom0 handler is a simple notification, but it could be used to make a meter widget in the future.

These three are what the tray icons (10.Widgets) call:

- liteqube.WifiSetState+off, +on: switch WiFi off or on in core-net
- liteqube.WifiList: the networks in reach, one per line: name in hexadecimal digits, signal, security, UUID of the saved connection or "-", and whether it is in use
- liteqube.WifiConnect+UUID: connect to a saved network

tor status
liteqube.SignalTor to dom0

- 0-99, boostrap
- 100 , connected
- 200 , disconnected
- status 500 (direct uplink), 501 (obfs4 uplink) and 999 (terminated) are obsoleted.


Access point changes are also set from core-net to core-tor (liteqube.TorSetAP) On this notification, when access point changes, the service shuts Tor
down, backs up the guard node configuration and restores AP-specific for new access point if one already exists, to prevent cross-AP fingerprinting.

core-tor-u, the experimental Tor unikernel, does not do this, on purpose. It has no liteqube.TorSetAP and uses the same guard node on every network, so somebody who watches two networks
can recognise you by it. It also picks a new guard at each start, unless you pin one with `--guard=FINGERPRINT` in its kernelopts. If you need a guard per access point, stay with core-tor.
With `USE_MIRAGE_TOR`, core-net's call reaches core-tor only while core-tor is running, and never starts it.

On the first run of Tor service, liteqube.WifiRequestAP is called in opposite direction (from core-tor to core-net), just to prepare initial TorSetAP before Tor
is initialized.
liteqube.WifiMonitor and liteqube.TorMonitor are core-net services to initiate SignalWifi and SignalTor updates to dom0 respectively.

liteqube.TorRestart restarts tor on core-tor

**USB**

liteqube.pkcs11+<client program> serves opensc's PKCS#11 module to the calling qube over p11-kit RPC, using a server build whose wire format matches the protocol version the client opens the connection with. The argument is the name of the client program, a convenience filter for policy rules and prompts, not a security boundary (see the USB section above).

liteqube.SignalStorage is just a generic notifier called from udev rules on core-usb; it reports new block devices, filesystems and its sizes to dom0.
No special handling on dom0 side exists.

**VPN**
liteqube.SignalVPN is another generic dom0 notifier service (status: connecting/connected/disconnected)

core-vpn-u answers three services, to dom0 only: liteqube.VpnConnect+<name>, liteqube.VpnDisconnect and liteqube.VpnStatus. They are what lq-vpn calls. It makes two calls itself: liteqube.SplitFile+<name>.conf to core-keys and liteqube.SignalVPN to dom0.

**RDP**

liteqube.RDP is called on RDP qube to run a gui remote destkop client (rdp or vnc, split xorg is not used), optionally using split-ssh as tunnel and core-keys to store the password.

**Audio**

liteqube.SoundVolume sets volume on core-sound (takes commands: MUTE, UNMUTE, UP, DOWN, NOOPi (report current volume)  or direct set in numeric range 1-100).
liteqube.SignalSound takes current status but does not actually do anything useful.

**Print**

liteqube.PrintFile is supposed to take the file from stdin and print it using argument as a name but the service was never here.


### Whonix-Workstation and Tor Browser with 'core-tor'
core-tor can take the place of sys-whonix as the gateway of Whonix-Workstation qubes. It serves what a workstation expects from its gateway:
- Whonix's per-application SOCKS ports with Whonix's stream isolation settings, at the workstation's hardcoded gateway address 10.152.152.10 and at core-tor's own address. One Tor instance isolates streams per port, so applications get separate circuits as they do with sys-whonix.
- DNS and transparent TCP for everything else.
- onion-grater, the filtered Tor control port, with Whonix's default profile. The workstation's sdwdate cannot set the clock without it, and Tor Browser uses it for New Identity. It is installed when `WHONIX_WORKSTATIONS` in 2.Network/install.sh is "True", the default. The installer then also switches Whonix workstations from sys-whonix to core-tor, and uninstalling switches them back.

Keep in mind:
- Attach workstations to core-tor directly, not to fw-tor. A workstation sends sdwdate's requests to its netvm's own address, and only core-tor answers there. Directly attached workstations also get separate circuits from each other.
- qvm-firewall rules of qubes attached to core-tor do not apply to traffic that core-tor sends through Tor.
- Tools that run in sys-whonix itself, such as onion services hosted on the gateway or the gateway side of sdwdate-gui, have no counterpart in core-tor. sys-whonix stays installed but no longer starts.
- The filtered control port answers every qube attached to core-tor, and any of them can request new circuits for all (NEWNYM), as with several workstations on one sys-whonix.

For Tor Browser, use a Whonix workstation, which is set up to reach these ports. Other qubes attached to core-tor or fw-tor are torified transparently and can use SOCKS port 9050 at core-tor's address. core-tor has no unfiltered control port.

### Using Thunderbird with split-gpg
Since version 78, Thunderbird uses built-in PGP implementation that does not work with split gpg. Here are the steps needed switch to using external gpg binary, assuming you already imported your gpg keys into core-keys and Thunderbird qubes:
1. Go to the Thunderbird preferences. In the "General" section you will find config editor at the bottom of the page.
2. Search for the 'mail.openpgp.allow_external_gnupg' key. Double click it in order to set it to true.
3. Find key id by running `gpg --list-secret-keys --keyid-format long`The output will look similar to this, with key id being FEDCBA9876543210 in the last line:
```
    sec#  rsa4096/0123456789ABCDEF 2023-01-01 [C]
          0123456789ABCDEF0123456789ABCDEF01234567
    uid                 [ unknown] Your Name <your.name@mailserver.com>
    ssb   rsa4096/FEDCBA9876543210 2023-01-01 [SE] [expires: 2026-01-01]
```
4. Tell Thunderbird to use your private key for a specific account: open account settings, go the the End-To-End Encryption section and under the section OpenPGP click Add Key;  Select External GnuPG key and enter key id from the previous step.
5. Export your public key by running `gpg --armor --export <key id>! > <filename>`
6. Import your public key: go to Tools->OpenPGP Key Manager, click on File->Import Public Key(s) from file and select the previously exported GPG key.
7. If you have additional identities and want to enable GPG encryption for those you can go to Account Settings->Main page->Manage Identities (at the bottom)->Add. Once identity is saved, edit it, go to the End-To-End Encryption Tab and set your key repeating steps 3-6 above.
8. In Account Settings->End-To-End Encryption set your default encrypt/sign settings
9. Restart Thunderbird and send a test email to check your new setup.

### Where things are written down
For those who change Liteqube. Each of these has one place, and the installers read it from there, so please don't write it into a script again:

| What | Where |
|---|---|
| settings, memory of the qubes, packages to install | the top of the part's `install.sh`; what several parts need is in `.lib/lib.sh` |
| a user's own settings | `~/.config/liteqube.conf` in dom0 |
| files for dom0 and the qubes, with their owners and modes | the part's `default*` folders, and the list `permissions` in each |
| packages that debian-core doesn't need | `1.Base/packages-removed` |
| policy rules in dom0 | `1.Base/rules`; the other parts still have theirs in `install.sh` |
| the qubes of a part, and the parts it needs | the part's `component` |

### Further development
Before 1.0 release
 - tray applet providing user-friendly access to liteqube functionality (network status at least, probably sound)
 - move everything to Ansible or Salt 

The following components will be added after 1.0 release:

 - RDP/VNC: polish vnc support
 - USB: add bluetooth support. Optional separate disposable qube for smartcards.
 - Dispvm core-net: suggest saving new WiFi accesspoints 
 - Base: add plausible deniability support for luks password, core-keys and vault qubes
 - Base: add secure boot support and ability to store luks key on TPM chip
 - GUI: create core-gui qube that works with video card directly
 - VPN: mirage-vpn support
 - Tor: rework architecure, move transparent redirection to firewall qube and disable packet forwarding in core-tor, making the whole system more secure and failsafe.

 
The following improvements can be made to further enhance security, stability and performance of the setup, but are currently not a priority:
 - Improve security of Liteqube systemd services using builtin systemd tools.
 - Use SELinux (preferred but very difficult due to lack of default profiles) or AppArmour (easier but possibly less secure) to improve security of the apps (networkmanager, tor, exim, getmail, etc) used.
 - Add accelerated (see #[130](https://github.com/mirage/qubes-mirage-firewall/issues/130)) mirage firewall.

### Changelog

25 December 2021, version 0.90 'Bare Essentials':
 - Initial relese
 - Includes base system, network and usb components
 
12 February 2022, version 0.91 'Almost There':
 - All changes to debian-core are now persistent and survive system updates
 - Added vpn, storage, vnc/rdp and audio qubes

26 June 2022, version 0.92
 - Added printing support
 - Added mirage firewall working on Qubes 4.1, switched to mirage firewall by default
 - Fixed empty folders not pulled into git repo, ruining the installation

01 January 2023, version 0.93:
 - Added mail qubes support
 - Complete functionality (files, passwords, ssh and gpg keys) for core-keys, lq-addkey script to make it easy for the users
 - Improved vpn to support OpenVPN, DNS-over-HTTP and on-the-fly connection switch
 - Added mic sharing for audio qube
 - Adjusted memory allocation for Qubes 4.1

21 August 2024, version 0.95:
 - First release by arkenoi after repository fork
 - Adjusted for Qubes 4.2
 - Debian templates migrated to Bookworm (12)
 - Added smart card support

27 December 2025, version 0.97:
 - Adjust for Qubes 4.3
 - Debian templates migrated to Trixie (13)
 - Mirage is back by default
 - WiFi support is fixed
 - Wired netvm option without Network-Manager
 - Smartcard support moved to main 3.USB installation
 - Better volume resizes and other bugfixes
 - Documented RPC calls
 
