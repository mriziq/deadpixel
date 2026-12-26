#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/DeadPixel.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for arch in arm64 x86_64; do
    target="$arch-apple-macos14.0"
    xcrun clang -target "$target" -fobjc-arc -c Sources/VirtualDisplay/VirtualDisplay.m -o "build/virtual-display-$arch.o"
    xcrun swiftc -target "$target" -import-objc-header Sources/VirtualDisplay/VirtualDisplay.h \
        Sources/*.swift "build/virtual-display-$arch.o" -o "build/DeadPixel-$arch"
done
xcrun lipo -create build/DeadPixel-arm64 build/DeadPixel-x86_64 -output "$app/Contents/MacOS/DeadPixel"
cp Info.plist "$app/Contents/Info.plist"
cp assets/DeadPixel.icns "$app/Contents/Resources/"
cp assets/OnboardingCalibration.png assets/OnboardingConfirmation.png "$app/Contents/Resources/"
codesign --force --sign "${DEADPIXELS_SIGN_IDENTITY:--}" --options runtime --timestamp=none "$app"
"$app/Contents/MacOS/DeadPixel" --self-test

if [[ ${1:-} == --dmg ]]; then
    stage="$(mktemp -d)"
    trap 'rm -rf "$stage"' EXIT
    ditto "$app" "$stage/DeadPixel.app"
    ln -s /Applications "$stage/Applications"
    version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
    image="build/DeadPixel-$version.dmg"
    hdiutil create -ov -format UDZO -volname DeadPixel -srcfolder "$stage" "$image"
    if [[ -n ${DEADPIXELS_SIGN_IDENTITY:-} ]]; then
        codesign --force --sign "$DEADPIXELS_SIGN_IDENTITY" --timestamp=none "$image"
    fi
fi
