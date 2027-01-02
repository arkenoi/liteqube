#!/bin/bash
# d18.sh, for dom0: upgrades this machine's Liteqube with its own upgrade.sh.
#   qvm-run -p work 'cat /tmp/d18.sh' > ~/lq-trial/d18.sh
#   bash ~/lq-trial/d18.sh            gets the release and shows what would change; changes nothing
#   bash ~/lq-trial/d18.sh go         the upgrade; shows the same list again and asks
#   bash ~/lq-trial/d18.sh usb        restarts core-usb; goes back by itself if the keyboard stays dead
#   bash ~/lq-trial/d18.sh restart    restarts the other running Liteqube qubes; asks
#   bash ~/lq-trial/d18.sh back       undoes the upgrade; then "restart" once more
#   bash ~/lq-trial/d18.sh keep       keeps it and deletes the copy of the old debian-core
# It never restarts a qube that gives others their network.
set -uo pipefail
COMMIT=6d43bdaa6936b755bbdb1277d659ce5f9e221e01
SHA=7768a2cef05c6eaaacc9f49af2d164f73ce614ec30226fb3a984276d7ff6657b
SRC=${SRC:-work}
TRIAL=$HOME/lq-trial
RELEASE=$TRIAL/liteqube-$COMMIT

die() { echo "STOPPED: $*"; exit 1; }
step() { echo; echo "== $*"; }
exists() { qvm-check --quiet "$1" > /dev/null 2>&1; }
running() { qvm-check --quiet --running "$1" > /dev/null 2>&1; }
pref() { qvm-prefs "$1" "$2" 2> /dev/null; }

get_release() {
    [ -x "$RELEASE/upgrade.sh" ] && return 0
    step "Getting Liteqube ${COMMIT:0:7} through $SRC"
    local t=$TRIAL/liteqube.tar.gz
    qvm-run --no-gui -p "$SRC" "curl -sfL https://github.com/arkenoi/liteqube/archive/$COMMIT.tar.gz" < /dev/null > "$t"
    echo "$SHA  $t" | sha256sum -c --quiet - || { rm -f "$t"; die "the download is not the tested release"; }
    tar -C "$TRIAL" -xzf "$t" || die "could not unpack it"
    rm -f "$t"
}

# The network of this machine must not depend on what the upgrade touches.
check_network() {
    local q t
    step "Network qubes: unikernels, so the upgrade changes nothing in them and restarts none"
    for q in core-net-u fw-net core-tor-u fw-tor; do
        exists "$q" || { echo "  $q: not there"; continue; }
        t=$(pref "$q" template) || t=""
        echo "  $q: $(running "$q" && echo running || echo off), kernel $(pref "$q" kernel)"
        # a unikernel has nothing from debian-core
        if [ "$t" = debian-core ] || [ "$(pref "$t" template)" = debian-core ]; then die "$q is made from debian-core, so it is not the unikernel this script expects"; fi
    done
    # The upgrade may start core-update for downloads, and Qubes then starts all that is above it.
    if exists core-update; then
        q=core-update
        while q=$(pref "$q" netvm) && [ -n "$q" ] && [ "$q" != None ]; do
            running "$q" || die "core-update gets its network through $q, which is off. The upgrade might start it, and that could cut off this machine."
            echo "  above core-update: $q, running"
        done
    fi
}

# Running qubes that use debian-core, directly or through a template for disposables.
users_of_core() {
    qvm-ls --raw-data --fields NAME,STATE,TEMPLATE | awk -F'|' '
        { state[$1] = $2; tpl[$1] = $3 }
        END { for (q in tpl) if (state[q] == "Running" && (tpl[q] == "debian-core" || tpl[tpl[q]] == "debian-core")) print q }' | sort
}

restart() {
    local q list=() a left=0
    step "Running qubes that use debian-core"
    for q in $(users_of_core); do
        if [ "$q" = core-usb ]; then echo "  $q: not here, use: d18.sh usb"
        elif [ "$(pref "$q" provides_network)" = True ]; then echo "  $q: gives others their network, LEFT ALONE; it changes at the next restart of the computer"
        elif [[ $q =~ ^disp[0-9]+$ ]]; then echo "  $q: a disposable, close it yourself"
        elif [ "$q" = core-keys ]; then list=("$q" "${list[@]}")       # first: others ask it when they start
        else list+=("$q"); fi
    done
    [ "${#list[@]}" -gt 0 ] || { echo "  nothing to restart"; return 0; }
    echo "  to restart, one by one: ${list[*]}"
    read -r -p "Restart them now? [y/N] " a
    [ "$a" = y ] || die "nothing was restarted"
    for q in "${list[@]}"; do
        echo "$q"
        if qvm-shutdown --wait "$q" < /dev/null && qvm-start --skip-if-running "$q" < /dev/null && running "$q"; then continue; fi
        echo "  $q DID NOT COME BACK"; left=1
    done
    [ "$left" = 0 ] || die "see above. To undo the upgrade: bash ~/lq-trial/d18.sh back"
    echo "All of them run again."
}

[ "$(id -u)" != 0 ] || die "run this as your normal user"
mkdir -p "$TRIAL"
case "${1:-}" in
    "") get_release; check_network
        cd "$RELEASE" && ./upgrade.sh --check || exit 1
        step "Before you go on"
        echo "Read the list above. Files you changed yourself: less ~/.liteqube-upgrade/check.diff"
        echo "Leave out hints of the kind 'qvm-prefs ... netvm core-tor': the upgrade doesn't recognise core-tor-u here."
        echo "If all is fine: bash ~/lq-trial/d18.sh go" ;;
    go) get_release; check_network; cd "$RELEASE" && ./upgrade.sh ;;
    usb) cd "$RELEASE" && ./upgrade.sh --try-usb ;;
    restart) restart ;;
    back) cd "$RELEASE" && ./upgrade.sh --rollback ;;
    keep) cd "$RELEASE" && ./upgrade.sh --finalize ;;
    *) die "use it without a word, or with go, usb, restart, back or keep" ;;
esac
