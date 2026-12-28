#!/bin/zsh
# Packages build/Tockpin.app into a drag-to-Applications disk image and checks it opens.
# TOCKPIN_SIGN_IDENTITY also signs the image, which notarization needs (docs/RELEASING.md).
set -eu
cd "${0:A:h}/.."
out=${1:?usage: Tools/MakeDMG.sh build/Tockpin.dmg}
stage=build/dmg-stage
draft=build/dmg-draft.dmg
rm -rf "$stage" "$draft" && mkdir -p "$stage"
ditto build/Tockpin.app "$stage/Tockpin.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname Tockpin -srcfolder "$stage" -fs HFS+ -format UDRW -ov "$draft" >/dev/null

# Finder stores the window layout inside the image. The image still works without it, so a Mac where
# Finder can't be scripted only loses the layout.
attached=$(hdiutil attach -readwrite -noverify -noautoopen "$draft")
volume=$(sed -n 's|.*\(/Volumes/.*\)|\1|p' <<< "$attached")
device=$(awk '/^\/dev\// {print $1; exit}' <<< "$attached")
osascript - "${volume:t}" <<'SCRIPT' || echo "::warning::Finder didn't set the disk image layout."
on run {volumeName}
  with timeout of 60 seconds
    tell application "Finder"
      tell disk volumeName
        open
        set w to container window
        set current view of w to icon view
        set toolbar visible of w to false
        set statusbar visible of w to false
        set bounds of w to {200, 140, 760, 500}
        set o to icon view options of w
        set arrangement of o to not arranged
        set icon size of o to 112
        set text size of o to 13
        set position of item "Tockpin.app" to {150, 160}
        set position of item "Applications" to {410, 160}
        close
        open
        update without registering applications
        delay 2
        close
      end tell
    end tell
  end timeout
end run
SCRIPT
sync
test -s "$volume/.DS_Store" && echo "Disk image layout saved" || true
# By device: a busy image can lose its volume on the first try and still be attached.
for attempt in 1 2 3 4 5; do hdiutil detach "$device" >/dev/null && break; [[ $attempt == 5 ]] && exit 1; sleep 2; done
hdiutil convert "$draft" -format UDZO -ov -o "$out" >/dev/null
rm -f "$draft"
if [[ -n ${TOCKPIN_SIGN_IDENTITY:-} ]]; then codesign --force --timestamp --sign "$TOCKPIN_SIGN_IDENTITY" "$out"; fi

mount=$(mktemp -d)
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$out" >/dev/null
codesign --verify --deep --strict --verbose=2 "$mount/Tockpin.app"
test -x "$mount/Tockpin.app/Contents/MacOS/Tockpin"
echo "Architectures: $(xcrun lipo -archs "$mount/Tockpin.app/Contents/MacOS/Tockpin")"
spctl -a -vv "$mount/Tockpin.app" || echo "Gatekeeper rejects this build as expected: it isn't notarized."
hdiutil detach "$mount" >/dev/null
