#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p build/Tockpin.app/Contents/MacOS
cp Info.plist build/Tockpin.app/Contents/
xcrun clang -fobjc-arc -fobjc-exceptions -mmacosx-version-min=14.0 -c Sources/DragAudio.m -o build/DragAudio.o
xcrun swiftc -module-cache-path build/ModuleCache -swift-version 5 -enable-bare-slash-regex -O -target "$(uname -m)-apple-macos14.0" Sources/*.swift build/DragAudio.o -framework AVFoundation -o build/Tockpin.app/Contents/MacOS/DeskTempo
mkdir -p build/Tockpin.app/Contents/Resources
./Tools/MakeIcon.sh
cp -R Resources/Hugeicons build/Tockpin.app/Contents/Resources/
python3 Tools/GenerateSounds.py build/Tockpin.app/Contents/Resources/SoundPack
# Notification Center looks up named sounds in the bundle's resource root.
cp build/Tockpin.app/Contents/Resources/{SoundPack/reminder.wav,TockpinAlertPong.wav}
cp build/Tockpin.app/Contents/Resources/{SoundPack/notification.wav,TockpinAlertNotification.wav}
cp build/Tockpin.app/Contents/Resources/{SoundPack/task.wav,TockpinAlertTask.wav}
codesign --force --sign - build/Tockpin.app
codesign --verify --strict build/Tockpin.app
