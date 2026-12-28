#!/bin/zsh
# Opens each screen of build/Tockpin.app with sample data and captures the display.
# usage: Tools/Screenshots.sh build/shots
set -u
cd "${0:A:h}/.."
out=${1:?usage: Tools/Screenshots.sh build/shots}
mkdir -p "$out"
shoot() {
  local name=$1; shift
  build/Tockpin.app/Contents/MacOS/Tockpin --visual-fixture "$@" & local pid=$!
  sleep 4
  screencapture -x "$out/$name.png" || echo "::warning::Couldn't capture $name"
  kill $pid 2>/dev/null; wait $pid 2>/dev/null
}
for scene in widget timers timer-menu composer drag editor invalid late save-failed alert alert-task history upcoming welcome menu; do shoot "$scene" --scene=$scene; done
for scene in widget history; do shoot "$scene-dark" --scene=$scene --dark; done
for scene in welcome-1 welcome-2 welcome-3 settings-banner settings-error assistant-asking assistant-paired; do shoot "$scene" --scene=$scene; done
tabs=(general widget notifications focus assistants shortcuts about)
for i in {1..$#tabs}; do shoot "settings-$tabs[$i]" --settings-tab=$((i - 1)); done
shoot settings-widget-dark --settings-tab=1 --dark

# The README's pictures: one region of a plain page, at 2x when the display has such a mode.
# On CI this switches the display, so it comes last.
width=$(swift - <<'SWIFT'
import CoreGraphics
import Foundation
let display = CGMainDisplayID()
let all = CGDisplayCopyAllDisplayModes(display, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
let sharp = all.filter { $0.pixelWidth == 2 * $0.width && (900...1500).contains($0.width) }.max { $0.width < $1.width }
for mode in all { FileHandle.standardError.write("mode \(mode.width)x\(mode.height) pixels \(mode.pixelWidth)\n".data(using: .utf8)!) }
if ProcessInfo.processInfo.environment["CI"] != nil, let sharp {
    var change: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&change)
    CGConfigureDisplayWithDisplayMode(change, display, sharp, nil)
    CGCompleteDisplayConfiguration(change, .forSession)
}
print(CGDisplayBounds(display).width.formatted(.number.grouping(.never)))
SWIFT
)
echo "README display width: $width"
sleep 3
for scene in readme-widget readme-drag readme-alert readme-menu; do shoot "$scene" --scene=$scene; done
for f in "$out"/readme-*.png; do echo "SHOT-BEGIN $(basename "$f" .png)-png"; base64 -i "$f" -b 3000; echo "SHOT-END"; done # TEMP
ls "$out"
