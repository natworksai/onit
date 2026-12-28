#!/bin/sh
# Builds OnIt.app in app/build. Needs Xcode's command line tools and Rust.
set -e
cd "$(dirname "$0")"
(cd ../core && cargo build --release)
# "--with-driver" puts a Cua Driver of its own inside the app.
if [ "$1" = --with-driver ]; then ./driver.sh; fi
swift build -c release
app=build/OnIt.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/OnIt.iconset
cp .build/release/OnIt ../core/target/release/onit-core "$app/Contents/MacOS/"
rm -f "$app/Contents/MacOS/cua-driver"
if [ "$1" = --with-driver ]; then cp build/driver/cua-driver "$app/Contents/MacOS/"; fi
cp Info.plist "$app/Contents/"
cp -R Resources/Fonts Resources/*.svg "$app/Contents/Resources/"
# The licences of what is inside the app.
licences="$app/Contents/Resources/Licences"
rm -rf "$licences"
mkdir -p "$licences/FluidAudio"
cp ../LICENSE ../THIRD_PARTY_NOTICES.md "$licences/"
cp -R .build/checkouts/FluidAudio/LICENSE .build/checkouts/FluidAudio/ThirdPartyLicenses "$licences/FluidAudio/"
if [ "$1" = --with-driver ]; then
  mkdir "$licences/CuaDriver"
  cp build/driver/LICENSE build/driver/THIRD_PARTY_NOTICES.md "$licences/CuaDriver/"
fi
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/onit-app-icon.png --out build/OnIt.iconset/icon_${size}x${size}.png >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/onit-app-icon.png --out build/OnIt.iconset/icon_${size}x${size}@2x.png >/dev/null
done
iconutil -c icns build/OnIt.iconset -o "$app/Contents/Resources/OnIt.icns"
# Signed for this Mac only. A public download needs a Developer ID and Apple's notarization.
# ONIT_SIGN names a signing identity. With one, macOS remembers the permissions from one build to the next.
codesign --force --deep --sign "${ONIT_SIGN:--}" "$app"
echo "Built $PWD/$app"
