#!/bin/sh -e
# Runs in debian-core. x11-xserver-utils depends on cpp, for xrdb only, and works without it. apt does nothing at all
# while a dependency is missing, so an empty package that provides cpp takes its place.

D="$(mktemp -d /root/liteqube-no-cpp.XXXXXX)"
mkdir "${D}/DEBIAN"
cat >"${D}/DEBIAN/control" <<'EOF'
Package: liteqube-no-cpp
Version: 1
Architecture: all
Maintainer: Liteqube <liteqube@localhost>
Provides: cpp
Conflicts: cpp
Description: empty stand-in for the C preprocessor
 Satisfies the dependency of x11-xserver-utils without installing cpp.
EOF
chmod 0755 "${D}" "${D}/DEBIAN"
dpkg-deb --root-owner-group --build "${D}" "${D}.deb" </dev/null
apt-mark unhold cpp cpp-14 cpp-x86-64-linux-gnu cpp-14-x86-64-linux-gnu </dev/null || true
apt-get -q -y install "${D}.deb" cpp- cpp-14- cpp-x86-64-linux-gnu- cpp-14-x86-64-linux-gnu- </dev/null
rm -rf "${D}" "${D}.deb"
