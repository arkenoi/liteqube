#!/bin/sh
# Build lq-tray as one file that runs in dom0 and in Debian alike, and check that it is the one that
# lq-tray.sha256 names. Everybody who builds this source gets the same file.
#
#   ./build.sh          build and check
#   ./build.sh --new    build after a change of the source, and write the new checksum

cd "$(dirname "${0}")" || exit 1
set -e
TARGET="x86_64-unknown-linux-musl"

# Names of directories end up in the binary: replace those of this computer
# Rust's own linker: the one of this computer would make a file of its own
export RUSTFLAGS="-C linker=rust-lld -C linker-flavor=ld.lld --remap-path-prefix=${CARGO_HOME:-${HOME}/.cargo}=/cargo --remap-path-prefix=${PWD}=/lq-tray"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-${PWD}/target}"
cargo build --locked --release --target "${TARGET}"
cp "${CARGO_TARGET_DIR}/${TARGET}/release/lq-tray" ./lq-tray

[ x"${1}" != x"--new" ] || sha256sum lq-tray > lq-tray.sha256
sha256sum --check lq-tray.sha256
