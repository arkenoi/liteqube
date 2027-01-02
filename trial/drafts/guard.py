#!/usr/bin/python3 -I
"""Stands in front of Qubes' commands while whole44.sh lets Liteqube's installers run.

It passes them on, except for what would touch a qube that was there before (FOLDER/foreign names them), a card,
or a disk volume. Each thing it stops or answers itself goes into FOLDER/guard.log.
Called through links with the commands' names in FOLDER/bin, which is the first folder in PATH.
"""
import os
import subprocess
import sys

BIN = os.path.dirname(os.path.abspath(sys.argv[0]))
DIR = os.path.dirname(BIN)
NAME, ARGS = os.path.basename(sys.argv[0]), sys.argv[1:]
WORDS = [a for a in ARGS if not a.startswith("-")]
OLD = "lq-try-old"          # stands for sys-net, sys-firewall and sys-usb, see settings in whole44.sh
UPLINK = "sys-firewall"     # what core-net gets in place of a card
SUDO = "sh cat chmod chown cp install ln mkdir mv rm rmdir sed stat tee test truncate".split()
PACKAGES = "zenity parted gdisk e2fsprogs dialog qubes-usb-proxy-dom0 qubes-input-proxy".split()

with open(DIR + "/foreign", encoding="ascii") as handle:
    FOREIGN = set(handle.read().split())
ENV = dict(os.environ, PATH=":".join(p for p in os.environ["PATH"].split(":") if os.path.abspath(p) != BIN))


def log(what):
    with open(DIR + "/guard.log", "a", encoding="utf-8") as handle:
        handle.write("%s: %s %s\n" % (what, NAME, " ".join(ARGS)))


def refuse():
    log("REFUSED")
    sys.exit("guard: refused: %s %s" % (NAME, " ".join(ARGS)))


def installed():
    listing = subprocess.run(["rpm", "-qa", "--qf", "%{NAME}\n"], stdout=subprocess.PIPE, text=True, check=True)
    return set(listing.stdout.split())


def real(*command):
    command = command or (NAME, *ARGS)
    sys.stdout.flush()
    os.execvpe(command[0], command, ENV)


if NAME == "sudo":
    tool = os.path.basename(ARGS[0]) if ARGS else ""
    if tool == "qubes-dom0-update":
        for package in [w for w in WORDS[1:] if w not in PACKAGES]:
            refuse()
        # one that is there isn't updated on the way
        if all(subprocess.call(["rpm", "-q", "--quiet", p]) == 0 for p in WORDS[1:]):
            log("left out, is installed")
            sys.exit(0)
        log("passed on")
        before = installed()
        sys.stdout.flush()
        result = subprocess.call([NAME, *ARGS], env=ENV)
        with open(DIR + "/packages.ours", "a", encoding="ascii") as handle:
            handle.writelines(p + "\n" for p in sorted(installed() - before))      # for the way back
        sys.exit(result)
    elif tool not in SUDO:      # lvresize and the like: the OLD system's volumes have the same names
        refuse()
    real()

if NAME == "qvm-pci":
    if WORDS[:1] == ["attach"]:
        if WORDS[1] == "core-net":
            log("stand-in, core-net's network comes from " + UPLINK)
            real("qvm-prefs", "core-net", "netvm", UPLINK)
        if WORDS[1] == "core-usb":
            log("left out, no controller")
            sys.exit(0)
        refuse()
    if WORDS not in ([], ["list"], ["ls"]):
        refuse()
    print("dom0:ff_ff.0  stand-in for a card  %s" % OLD)
    sys.exit(0)

if NAME == "qvm-ls":
    if "--raw-list" in ARGS:
        names = subprocess.run([NAME, *ARGS], env=ENV, stdout=subprocess.PIPE, text=True, check=True).stdout.split()
        print("\n".join(n for n in names if n not in FOREIGN and n != "dom0"))
        sys.exit(0)
    real()

# what the command is about: for "qvm-prefs QUBE netvm X" only the first word, a qube's volume is QUBE:NAME
about = {w.split(":")[0] for w in (WORDS[:1] if NAME in ("qvm-prefs", "qvm-features", "qvm-tags") else WORDS)}
if NAME == "qvm-clone":
    about = set(WORDS[-1:])     # the copy, not where it comes from: --class takes a word, too
if NAME == "qvm-shutdown" and "--all" in ARGS:
    refuse()
if about & FOREIGN or "dom0" in about:
    asks = (NAME in ("qvm-check", "qvm-ls") or
            NAME == "qvm-volume" and WORDS[:1] == ["info"] or
            NAME == "qvm-tags" and WORDS[1:] in ([], ["list"]) or
            NAME in ("qvm-prefs", "qvm-features") and len(WORDS) < 3 and
            not {"--set", "-s", "--default", "-D", "--unset"} & set(ARGS))
    if NAME == "qvm-service":
        log("left out")         # for Whonix' templates, which the installer expects to exist
        sys.exit(0)
    if not asks:
        refuse()
real()
