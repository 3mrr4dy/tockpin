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
for scene in widget timers timer-menu composer drag editor invalid late save-failed alert alert-task history upcoming welcome; do shoot "$scene" --scene=$scene; done
for scene in widget history; do shoot "$scene-dark" --scene=$scene --dark; done
tabs=(general widget notifications focus assistants shortcuts about)
for i in {1..$#tabs}; do shoot "settings-$tabs[$i]" --settings-tab=$((i - 1)); done
shoot settings-widget-dark --settings-tab=1 --dark
defaults write com.apple.universalaccess reduceTransparency -bool true
for scene in timers widget composer invalid; do shoot "opaque-$scene" --scene=$scene; done
shoot opaque-widget-dark --scene=widget --dark
defaults write com.apple.universalaccess reduceTransparency -bool false
for scene in timers widget composer invalid timer-menu; do shoot "frozen-$scene" --scene=$scene --frozen; done
ls "$out"
