#!/bin/sh
# Fetches the Cua Driver that ships inside OnIt.app, and checks it against the list published with its release.
# It is a copy of its own: a Cua Driver installed on this Mac is neither used nor changed.
set -e
cd "$(dirname "$0")"
version=0.87.0
name=cua-driver-rs-$version-darwin-$([ "$(uname -m)" = arm64 ] && echo arm64 || echo x86_64)-cli.tar.gz
from=https://github.com/trycua/cua/releases/download/cua-driver-rs-v$version
mkdir -p build/driver
cd build/driver
[ "$(cat version 2>/dev/null)" = "$version" ] && [ -x cua-driver ] && [ -f LICENSE ] && exit 0
rm -rf new && mkdir new
curl -fsSL "$from/$name" -o "new/$name"
curl -fsSL "$from/SHA256SUMS" -o new/SHA256SUMS
(cd new && grep " [*]\{0,1\}$name\$" SHA256SUMS | shasum -a 256 -c -)
tar xzf "new/$name" -C new
found=$(find new -type f -name cua-driver | head -1)
[ -n "$found" ] || { echo "No cua-driver in $name" >&2; exit 1; }
cp "$found" cua-driver
# Its licence has to travel with it.
find new -type f \( -name LICENSE -o -name THIRD_PARTY_NOTICES.md \) -exec cp {} . \;
[ -f LICENSE ] || { echo "No licence in $name" >&2; exit 1; }
chmod +x cua-driver
rm -rf new
echo $version > version
