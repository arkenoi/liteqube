#!/bin/sh -e
# Runs in gui-core after it was cloned from debian-core. On an existing installation /etc/protect came with the files of
# the other qubes, WiFi passwords among them. They have no place in qubes with windows. A deleted file can still be read
# from the disk, so overwrite them first. core-control is the qube of the tray icons, it is based on gui-core.

cd /etc/protect
for F in template.* checksum.* whitelist.* settings.* ; do
    case "${F#*.}" in
        ALL|debian-core*|gui-*|core-control|"*") ;;
        *) find "${F}" -type f -exec shred {} + ; rm -rf "${F}" ;;
    esac
done
