#!/usr/bin/python3
"""put-old.py MAIN OLD STATE: puts the files of the release in OLD over the installed Liteqube, in debian-core
(which must run) and in dom0. For from-098.sh only: it uses the engine of MAIN's upgrade.sh to tell which parts and
variants are installed (STATE). Files that MAIN has and OLD doesn't are deleted. Settings stay as they are, and so
do the packages and the policy."""
import shlex
import sys

main, old, state = sys.argv[1:]
sys.path.insert(0, main + '/.lib')
import upgrade as engine  # noqa: E402

detected = engine.load_state(state)['detect']
parts = engine.manifest(detected)


def files(release):
    engine.RELEASE = release
    return {(e['target'], e['path']): e for e in engine.payload_entries(detected, parts)[0]
            if e['cls'] == 'release' and not engine.is_config(e['path'])}


new, wanted = files(main), files(old)
in_core = engine.core_states(sorted({path for target, path in [*new, *wanted] if target == 'debian-core'}))
write = {'debian-core': [], 'dom0': []}
for (target, path), entry in wanted.items():
    now = in_core[path] if target == 'debian-core' else engine.dom0_state(path)
    entry['action'] = engine.decide(entry, now)
    if entry['action'] in ('file', 'link', 'dir'):
        write[target].append(entry)
gone = [key for key in new if key not in wanted and new[key]['type'] != 'dir']

script = engine._core_write_script(sorted(write['debian-core'], key=lambda e: (e['action'] != 'dir', e['path'])))
script += ''.join('rm -f %s\n' % shlex.quote(path) for target, path in gone if target == 'debian-core')
script += 'rm -f /etc/protect/replaced\n'       # 0.98 had no such list
engine.run_in_core('mount -o rw,remount /\n' + script, stream=True)
engine.apply_dom0_files(write['dom0'])
for target, path in gone:
    if target == 'dom0':
        engine._sudo('rm', '-f', path)
engine.RELEASE = old
engine.apply_bins(engine.plan_bins(parts))
for target in write:
    print('%s: %d written, %d deleted' % (target, len(write[target]), sum(t == target for t, _ in gone)))
    for entry in write[target]:
        print('  ' + entry['path'])
for target, path in sorted(gone):
    print('  deleted %s:%s' % (target, path))
