#!/usr/bin/python3
"""Make Debian packages for debian-core: .lib/make-packages.py VERSION DIRECTORY [FOLDER...]

Without a FOLDER: all of them. Each default* folder with a file named "package" becomes one package. That file says
what the package is called and needs. The files, their owners and modes come from "permissions", the list that the
installers use too.

A package replaces Liteqube's programs at each update. Your settings it leaves alone if you changed them (Debian calls
such files conffiles). Files named under Left-Out are not in the package: only the installer writes them.
The file "removed", if there is one, names files that older releases had: the package deletes them.

The same files and the same version give the same package, byte for byte, on any computer.
"""
import glob
import io
import os
import sys
import tarfile

# dpkg runs this before it replaces the files. Qubes have copies of the files in template.*: by this list,
# vm-boot-protect.sh tells an old version in a qube from a file that somebody changed there
PREINST = """#!/bin/sh
[ -d /etc/protect ] || exit 0
for FILE in %s ; do
    [ ! -f "$FILE" ] || sha256sum < "$FILE" | cut -d" " -f1 >> /etc/protect/replaced
done
[ ! -f /etc/protect/replaced ] || sort -u -o /etc/protect/replaced /etc/protect/replaced
rm -f %s
"""


def read_package(path):
    """The fields of a "package" file: lines like "Name: value", more lines of the same value begin with a space"""
    fields = {}
    with open(path) as file:
        for line in file.read().splitlines():
            if line.startswith('#'):
                continue
            if line.startswith(' '):
                fields[name] += line
            else:
                name, value = line.split(':', 1)
                fields[name] = value.strip()
    return fields


def mode_number(text):
    """'-rwxr-xr-x' is 0o755, and 's' instead of an 'x' adds a bit in front"""
    number = 0
    for letter in text[1:]:
        number = number * 2 + (letter not in '-ST')
    for place, bit in ((3, 0o4000), (6, 0o2000), (9, 0o1000)):
        if text[place] in 'sStT':
            number += bit
    return number


def is_setting(path, mode):
    """May you want to change this file? Everything in /etc that is not a program, and the start scripts of qubes"""
    if os.path.basename(path) in ('rc.local', 'qubes-firewall-user-script'):
        return True
    return path.startswith('/etc/') and not mode & 0o111


def tar_entry(path, kind, mode=0o755, owner='root', group='root'):
    entry = tarfile.TarInfo('.' + path)
    entry.type = kind
    entry.mode = mode
    # dpkg goes by the names if the template has them, so the numbers of this computer don't matter
    entry.uname, entry.gname = owner, group
    return entry


def read_files(folder, template, left_out):
    """The files that the folder has for the template: {path: (entry of the tar file, content)}"""
    files = {}
    with open(folder + '/permissions') as permissions:
        for line in permissions.read().splitlines():
            mode, owner, group, name = line.split('\t')
            if not name.startswith('./%s/' % template):
                continue
            source = folder + name[1:]
            path = name[len('./' + template):]
            if path in left_out:
                left_out.remove(path)
                continue
            if path.startswith('/lib/'):
                path = '/usr' + path         # in Debian /lib is a link to /usr/lib
            content = b''
            if os.path.islink(source):
                entry = tar_entry(path, tarfile.SYMTYPE, 0o777, owner, group)
                entry.linkname = os.readlink(source)
            elif os.path.isdir(source):
                entry = tar_entry(path, tarfile.DIRTYPE, mode_number(mode), owner, group)
            else:
                entry = tar_entry(path, tarfile.REGTYPE, mode_number(mode), owner, group)
                with open(source, 'rb') as file:
                    content = file.read()
                entry.size = len(content)
            files[path] = (entry, content)
    if left_out:
        sys.exit('%s/package: not in permissions: %s' % (folder, ' '.join(left_out)))
    # dpkg needs each directory above a file. One that exists already keeps its owner and mode
    for path in list(files):
        while (path := os.path.dirname(path)) != '/':
            files.setdefault(path, (tar_entry(path, tarfile.DIRTYPE), b''))
    return files


def make_tar(files):
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode='w:xz', format=tarfile.GNU_FORMAT) as tar:
        for path in sorted(files):
            entry, content = files[path]
            tar.addfile(entry, io.BytesIO(content))
    return data.getvalue()


def make_deb(path, control, files, removed):
    """A .deb is an "ar" archive of three files: the format's version, the description, and the files to install"""
    texts = {'/control': control}
    settings = [name for name, (entry, _) in sorted(files.items()) if entry.isreg() and is_setting(name, entry.mode)]
    if settings:
        texts['/conffiles'] = '\n'.join(settings) + '\n'
    copied = [name for name in sorted([*files, *removed]) if name.startswith('/etc/protect/template.')
              and (name in removed or files[name][0].isreg())]
    if copied or removed:
        texts['/preinst'] = PREINST % (' '.join(copied), ' '.join(removed))
    about = {}
    for name, text in texts.items():
        entry = tar_entry(name, tarfile.REGTYPE, 0o755 if name == '/preinst' else 0o644)
        entry.size = len(text.encode())
        about[name] = (entry, text.encode())
    with open(path, 'wb') as deb:
        deb.write(b'!<arch>\n')
        for name, data in (('debian-binary', b'2.0\n'), ('control.tar.xz', make_tar(about)),
                           ('data.tar.xz', make_tar(files))):
            deb.write(b'%-16s%-12d%-6d%-6d%-8o%-10d`\n' % (name.encode(), 0, 0, 0, 0o100644, len(data)))
            deb.write(data + b'\n' * (len(data) % 2))


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__.splitlines()[0])
    version, directory = sys.argv[1], os.path.abspath(sys.argv[2])
    os.chdir(os.path.dirname(os.path.abspath(__file__)) + '/..')
    os.makedirs(directory, exist_ok=True)
    for folder in sys.argv[3:] or sorted(map(os.path.dirname, glob.glob('[0-9]*/default*/package'))):
        fields = read_package(folder + '/package')
        files = read_files(folder, fields.pop('Template', 'debian-core'), fields.pop('Left-Out', '').split())
        removed = []
        if os.path.exists(folder + '/removed'):
            with open(folder + '/removed') as file:
                removed = file.read().split()
        fields.update({'Version': version, 'Architecture': 'all', 'Section': 'admin', 'Priority': 'optional',
                       'Maintainer': 'Liteqube <https://github.com/arkenoi/liteqube>'})
        control = ''.join('%s: %s\n' % field for field in fields.items())
        name = '%s_%s_all.deb' % (fields['Package'], version)
        make_deb(os.path.join(directory, name), control, files, removed)
        print('%s  from %s' % (name, folder))


main()
