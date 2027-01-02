set -e
N="$(git rev-parse HEAD)"; git worktree add -q /tmp/old origin/main; git worktree add -q /tmp/new "$N"
/tmp/old/test/install/run.sh network rdp print audio
for P in 1.Base 6.RDP 8.Print .lib test ; do docker exec lq-dom0 rm -rf "/home/user/liteqube/$P"; docker cp --quiet "/tmp/new/$P" "lq-dom0:/home/user/liteqube/$P"; done
docker exec lq-dom0 chown -R user /home/user/liteqube
docker exec --user user --workdir /home/user/liteqube -i lq-dom0 bash -c '
  read() { [ "$*" = INPUT ] || builtin read "$@" ; }; export -f read
  run() { echo "::group::$1 $2"; ( cd $1 && ./$2 ) > /tmp/out 2>&1 || { tail -40 /tmp/out; tail -n 12 /qubes.calls; exit 1; }; cat /tmp/out; echo "::endgroup::"; echo ">>> $1"; grep -a "KEEP\|REMOV.*SERVER\|COULD" /tmp/out; }
  L="dpkg-query -W -f=\"\\\${Package} \\\${Installed-Size}\n\" | sort"
  list() { qvm-start $1; qrexec-client -d $1 root:"$L" </dev/null > $2; awk "{s+=\$2} END {printf \"$1: %d MB in %d packages\n\", s/1024, NR}" $2; qvm-shutdown $1; }
  list debian-core /tmp/a
  run 1.Base install-gui.sh; run 6.RDP install.sh; run 8.Print install.sh; run 1.Base install-gui.sh
  list debian-core /tmp/b; list gui-core /tmp/c
  echo "--- gone from debian-core"; comm -23 <(cut -d" " -f1 /tmp/a | sort) <(cut -d" " -f1 /tmp/b | sort) | xargs; echo "--- new"; comm -13 <(cut -d" " -f1 /tmp/a | sort) <(cut -d" " -f1 /tmp/b | sort) | xargs
  echo "--- largest left"; sort -k2 -rn /tmp/b | head -25 | xargs
  for P in 1.Base 6.RDP 7.Audio 8.Print ; do test/install/check.sh $P || exit 1; done'
