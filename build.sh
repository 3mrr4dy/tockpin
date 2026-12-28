#!/bin/zsh
# usage: ./build.sh          universal app (Apple silicon and Intel), as released
#        ./build.sh --fast   this Mac's architecture only, for development
# TOCKPIN_SIGN_IDENTITY signs with a certificate from the keychain instead of ad hoc (docs/RELEASING.md).
set -eu
cd "${0:A:h}"
archs=(arm64 x86_64)
case ${1:-} in
  "") ;;
  --fast) archs=("$(uname -m)") ;;
  *) echo "usage: ./build.sh [--fast]" >&2; exit 64 ;;
esac
app=build/Tockpin.app
mkdir -p $app/Contents/MacOS build/ModuleCache
cp Info.plist $app/Contents/
if [[ $(/usr/libexec/PlistBuddy -c "Print :TockpinAssistants" Info.plist) != true ]]; then
  # Without assistants nothing should answer tockpin:// links, and the app doesn't need the service's address.
  /usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" -c "Delete :TockpinHostedOrigin" $app/Contents/Info.plist
fi

compile() {
  local arch=$1 target=$1-apple-macos14.0 out=build/obj/$1
  mkdir -p $out
  xcrun clang -fobjc-arc -fobjc-exceptions -target $target -c Sources/DragAudio.m -o $out/DragAudio.o
  xcrun swiftc -module-cache-path build/ModuleCache -swift-version 5 -enable-bare-slash-regex -O -wmo -target $target \
    Sources/*.swift $out/DragAudio.o -framework AVFoundation -o $out/Tockpin
}
jobs=()
for arch in $archs; do compile $arch & jobs+=($!); done
for job in $jobs; do wait $job; done
xcrun lipo -create build/obj/${^archs}/Tockpin -output $app/Contents/MacOS/Tockpin
echo "Architectures: $(xcrun lipo -archs $app/Contents/MacOS/Tockpin)"

mkdir -p $app/Contents/Resources
./Tools/MakeIcon.sh
cp -R Resources/Hugeicons $app/Contents/Resources/
python3 Tools/GenerateSounds.py $app/Contents/Resources/SoundPack
# Notification Center looks up named sounds in the bundle's resource root.
cp $app/Contents/Resources/{SoundPack/reminder.wav,TockpinAlertPong.wav}
cp $app/Contents/Resources/{SoundPack/notification.wav,TockpinAlertNotification.wav}
cp $app/Contents/Resources/{SoundPack/task.wav,TockpinAlertTask.wav}

# Local builds use the hardened runtime too, so a missing entitlement shows up before a signed release does.
identity=${TOCKPIN_SIGN_IDENTITY:--}
sign=(--force --options runtime --entitlements Tools/Tockpin.entitlements --sign $identity)
[[ $identity == - ]] || sign+=(--timestamp)
codesign $sign $app
codesign --verify --strict $app
