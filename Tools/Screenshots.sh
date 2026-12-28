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
for scene in entry-arabic entry-arabic-title entry-arabic-card entry-arabic-menu; do shoot "$scene" --scene=$scene -AppleLanguages "(ar)" -AppleLocale ar_EG; done
for scene in entry-long entry-contrast entry-frosted; do shoot "$scene" --scene=$scene; done
for scene in widget history; do shoot "$scene-dark" --scene=$scene --dark; done
for scene in welcome-1 welcome-2 welcome-3 settings-banner settings-error assistant-asking assistant-paired; do shoot "$scene" --scene=$scene; done
tabs=(general widget notifications focus assistants shortcuts about)
for i in {1..$#tabs}; do shoot "settings-$tabs[$i]" --settings-tab=$((i - 1)); done
shoot settings-widget-dark --settings-tab=1 --dark
ls "$out"
