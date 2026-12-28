#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p build
xcrun swiftc -module-cache-path build/ModuleCache -enable-bare-slash-regex Sources/Model.swift Sources/RemoteReminder.swift Sources/{DurationEntry,QuickGeometry,EntryMotion,WidgetVisibility,AlertGeometry,TimerReading,DragCues}.swift Tests/{ModelTests,WidgetTests}.swift -o build/model-tests
./build/model-tests

python3 Tools/GenerateSounds.py build/sounds
xcrun clang -fobjc-arc -fobjc-exceptions -c Sources/DragAudio.m -o build/DragAudio-test.o
xcrun swiftc -module-cache-path build/ModuleCache Sources/{Cues,DragAudioSession,DragCues}.swift Tests/SoundFilesCheck.swift build/DragAudio-test.o -framework AVFoundation -o build/sound-files-check
./build/sound-files-check build/sounds
