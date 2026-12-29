#!/bin/zsh
# Opens each screen of build/Tockpin.app with sample data and captures the display.
# usage: Tools/Screenshots.sh build/shots
set -u
region=()
cd "${0:A:h}/.."
out=${1:?usage: Tools/Screenshots.sh build/shots}
mkdir -p "$out"
shoot() {
  local name=$1; shift
  build/Tockpin.app/Contents/MacOS/Tockpin --visual-fixture "$@" & local pid=$!
  sleep 4
  screencapture -x $region "$out/$name.png" || echo "::warning::Couldn't capture $name"
  kill $pid 2>/dev/null; wait $pid 2>/dev/null
}
for scene in widget timers timer-menu composer drag editor invalid late save-failed alert alert-task history upcoming welcome menu missed missed-list missed-before; do shoot "$scene" --scene=$scene; done
for scene in entry-arabic entry-arabic-title entry-arabic-card entry-arabic-menu; do shoot "$scene" --scene=$scene -AppleLanguages "(ar)" -AppleLocale ar_EG; done
for scene in entry-long entry-contrast entry-frosted; do shoot "$scene" --scene=$scene; done
for scene in events-empty events-list events-add-app events-add-startup events-add-wake events-add-missing events-add-invalid events-edit events-edit-missing-app events-eight events-eight-added events-save-failed events-delete events-menu events-menu-timer; do shoot "$scene" --scene=$scene; done
# Nothing in an app can stand in for this setting, and not every Mac lets a script change it.
if defaults write com.apple.universalaccess increaseContrast -bool true; then
  for scene in events-list events-add-invalid; do shoot "$scene-contrast" --scene=$scene; done
  defaults delete com.apple.universalaccess increaseContrast
fi
# The app list holds what is running.
open -gj -a Calculator; open -gj -a TextEdit; sleep 2
shoot events-add-open-app --scene=events-add-open-app
shoot events-apps --scene=events-apps
killall Calculator TextEdit
for scene in widget history missed-list events-empty events-list events-add-startup events-add-invalid; do shoot "$scene-dark" --scene=$scene --dark; done
for scene in welcome-1 welcome-2 welcome-3 settings-banner settings-error assistant-asking assistant-paired; do shoot "$scene" --scene=$scene; done
tabs=(general widget notifications focus assistants shortcuts about)
for i in 1 2 3 4 6 7; do shoot "settings-$tabs[$i]" --settings-tab=$((i - 1)); done
shoot settings-widget-dark --settings-tab=1 --dark

# The README's pictures: one region of a plain page. They're 2x on a Retina display.
size=($(swift -e 'import CoreGraphics; let b = CGDisplayBounds(CGMainDisplayID()); print(Int(b.width), Int(b.height))'))
if (( $#size == 2 )); then
  region=(-R $((size[1] / 2 - 240)),30,480,84)
  for scene in readme-widget readme-drag; do shoot "$scene" --scene=$scene; done
  region=(-R 0,30,$size[1],$((size[2] - 30))); shoot readme-alert --scene=readme-alert
  region=(-R $((size[1] - 324)),0,324,404); shoot readme-menu --scene=readme-menu
fi
ls "$out"
