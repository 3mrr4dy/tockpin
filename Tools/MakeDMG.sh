#!/bin/zsh
# Packages build/Tockpin.app into a drag-to-Applications disk image and checks it opens.
set -eu
cd "${0:A:h}/.."
out=${1:?usage: Tools/MakeDMG.sh build/Tockpin.dmg}
stage=build/dmg-stage
rm -rf "$stage" && mkdir -p "$stage"
ditto build/Tockpin.app "$stage/Tockpin.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname Tockpin -srcfolder "$stage" -ov -format UDZO "$out"
mount=$(mktemp -d)
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$out" >/dev/null
codesign --verify --deep --strict --verbose=2 "$mount/Tockpin.app"
test -x "$mount/Tockpin.app/Contents/MacOS/Tockpin"
spctl -a -vv "$mount/Tockpin.app" || echo "Gatekeeper rejects this build as expected: it has no Developer ID."
hdiutil detach "$mount" >/dev/null
