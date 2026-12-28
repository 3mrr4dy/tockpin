#!/bin/bash
S=$(xcrun --show-sdk-path); echo "SDK $S"; F=$S/System/Library/Frameworks
echo "== NSWorkspace.h"; grep -nE -B14 "NSWorkspace(DidLaunchApplication|DidActivateApplication|WillLaunchApplication|DidWake|WillSleep|ScreensDidSleep|ScreensDidWake|SessionDidBecomeActive|SessionDidResignActive)Notification" $F/AppKit.framework/Headers/NSWorkspace.h
echo "== NSWorkspace.h runningApplications"; grep -n -B8 "runningApplications" $F/AppKit.framework/Headers/NSWorkspace.h
echo "== NSRunningApplication.h"; grep -n -B4 "bundleIdentifier;\|finishedLaunching;" $F/AppKit.framework/Headers/NSRunningApplication.h
echo "== CGSession.h"; sed -n '/CGSessionCopyCurrentDictionary/,$p' $F/CoreGraphics.framework/Headers/CGSession.h
echo "== searches"; grep -rn "screenIsLocked\|screenIsUnlocked\|ScreenIsLocked" $F --include=*.h --include=*.tbd | head; grep -rn "bootsessionuuid" $S/usr/include | head
echo "== IOPMLib.h"; grep -nE -B3 -A12 "kIOMessageSystemHasPoweredOn|kIOMessageSystemWillPowerOn" $F/IOKit.framework/Headers/pwr_mgt/IOPMLib.h | head -90
