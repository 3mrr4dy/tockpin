#!/bin/bash
# Throwaway. Every phase is marked in the probe's log so events can be tied to what caused them.
cd "$(dirname "$0")" || exit 1
W=/tmp/event-probe-work; mkdir -p $W; LOG=/tmp/event-probe.log
mark() { echo "$(date +%H:%M:%S).--- ## $*" >> $LOG; }
bundle() { # name, id or "", extra plist lines, binary
  local c="$W/$1.app/Contents"; mkdir -p "$c/MacOS"; cp "$4" "$c/MacOS/$1"
  { echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
    echo "<key>CFBundleExecutable</key><string>$1</string><key>CFBundleName</key><string>$1</string><key>CFBundlePackageType</key><string>APPL</string>"
    [ -n "$2" ] && echo "<key>CFBundleIdentifier</key><string>$2</string>"
    echo "$3</dict></plist>"; } > "$c/Info.plist"
  codesign -fs - "$W/$1.app" 2>&1 | grep -v replacing
}
swiftc -O -suppress-warnings Probe.swift -o $W/probe && swiftc -O Target.swift -o $W/target || exit 1
UI='<key>LSUIElement</key><true/>'
bundle EvProbe test.evprobe "$UI" $W/probe
bundle Normal test.normal "" $W/target
bundle MenuBar test.menubar "$UI" $W/target
bundle Background test.background '<key>LSBackgroundOnly</key><true/>' $W/target
bundle Late test.late "$UI<key>LATE</key><true/>" $W/target
bundle NoId "" "" $W/target

echo "== macOS"; sw_vers
echo "== boot session"
for i in 1 2; do $W/EvProbe.app/Contents/MacOS/EvProbe --boot; done
echo "sysctl: $(sysctl -n kern.bootsessionuuid)  boottime: $(sysctl -n kern.boottime)"
cp -R $W/EvProbe.app $W/Boxed.app
echo '<?xml version="1.0"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>' > $W/box.plist
codesign -fs - --entitlements $W/box.plist $W/Boxed.app; $W/Boxed.app/Contents/MacOS/EvProbe --boot

open $W/EvProbe.app; sleep 4
echo one > $W/one.txt; echo two > $W/two.txt
mark "TextEdit: launch with a document"; open -a TextEdit $W/one.txt; sleep 5
mark "TextEdit: second document while running"; open -a TextEdit $W/two.txt; sleep 4
mark "Calculator: launch"; open -a Calculator; sleep 5
mark "TextEdit: open again while running (switch)"; open -a TextEdit; sleep 3
mark "Calculator: quit"; pkill -x Calculator; sleep 3
mark "Calculator: relaunch"; open -a Calculator; sleep 4
mark "Safari: launch"; open -a Safari; sleep 7
mark "Normal: launch in background (open -g)"; open -g $W/Normal.app; sleep 3
mark "Normal: second instance (open -n)"; open -n $W/Normal.app; sleep 3
mark "Normal: run its executable directly"; pkill -x Normal; sleep 1; $W/Normal.app/Contents/MacOS/Normal & sleep 3
mark "MenuBar: launch LSUIElement app"; open $W/MenuBar.app; sleep 3
mark "Background: launch LSBackgroundOnly app"; open $W/Background.app; sleep 3
mark "Late: LSUIElement app that becomes a normal app after 2 s"; open $W/Late.app; sleep 5
mark "NoId: app without a bundle identifier"; open $W/NoId.app; sleep 3
mark "bare executable, no bundle"; $W/target & sleep 3
mark "display sleep"; pmset displaysleepnow; sleep 8
mark "display wake"; caffeinate -u -t 2; sleep 5
mark "screen saver start"; open -a ScreenSaverEngine; sleep 6
mark "screen saver stop"; pkill -x ScreenSaverEngine; sleep 4
mark "lock"; $W/EvProbe.app/Contents/MacOS/EvProbe --lock >> $LOG 2>&1; sleep 8
mark "launch an app while locked"; open -a Chess; sleep 5
mark "display sleep while locked"; pmset displaysleepnow; sleep 8
mark "display wake while locked"; caffeinate -u -t 2; sleep 5
mark "end"
echo "== event log"; cat $LOG
echo "== privacy checks naming the probe"
log show --last 4m --style compact --predicate 'process == "tccd" AND eventMessage CONTAINS "evprobe"' 2>/dev/null | cut -c1-260 | head -20
echo "== windows of prompt agents"; ps -axo comm | grep -iE "UserNotificationCenter|SecurityAgent|universalAccessAuth" | sort | uniq -c
echo "== power"; pmset -g cap; pmset -g; pmset -g assertions | head -30; pmset -g log | grep -E " (Sleep|Wake|DarkWake|Notification) " | tail -12
pkill -x EvProbe; pkill -x Normal; pkill -f $W/ ; true
