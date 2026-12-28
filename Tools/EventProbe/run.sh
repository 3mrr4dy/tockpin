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
mark "TextEdit: launch with a document"; open -a TextEdit $W/one.txt; sleep 6
mark "TextEdit: second document while running, in front"; open -a TextEdit $W/two.txt; sleep 4
mark "Normal: launch"; open $W/Normal.app; sleep 4
mark "TextEdit: first document again while behind"; open -a TextEdit $W/one.txt; sleep 4
mark "TextEdit: quit"; pkill -x TextEdit; sleep 3
mark "TextEdit: relaunch"; open -a TextEdit; sleep 5
mark "MenuBar: launch LSUIElement app"; open $W/MenuBar.app; sleep 4
mark "MenuBar: open again while running"; open $W/MenuBar.app; sleep 4
mark "Late: LSUIElement app that becomes a normal app after 2 s"; open $W/Late.app; sleep 7
mark "lock, no screen saver"; $W/EvProbe.app/Contents/MacOS/EvProbe --lock >> $LOG 2>&1; sleep 8
mark "display sleep while locked"; pmset displaysleepnow; sleep 6
mark "display wake while locked"; caffeinate -u -t 2; sleep 4
mark "second probe started while locked, apps already running"; open -n $W/EvProbe.app; sleep 4
mark "end"
echo "== event log"; cat $LOG
echo "== privacy requests by the probe (service only), prompts, denials"
log show --last 3m --style compact --predicate 'process == "tccd"' 2>/dev/null > $W/tcc.txt
ids=$(grep -o 'msgID=[0-9.]*, subject=test.evprobe' $W/tcc.txt | grep -o '[0-9][0-9.]*' | sort -u)
for id in $ids; do grep -F "msgID=$id," $W/tcc.txt | grep -E "AUTHREQ_CTX|AUTHREQ_RESULT|AUTHREQ_PROMPTING" | grep -oE "AUTHREQ_[A-Z]+|service=[A-Za-z\"]+|authValue=[0-9]+|preflight=[a-z]+" | tr '\n' ' '; echo; done | sort | uniq -c
echo "prompts for anyone: $(grep -c AUTHREQ_PROMPTING $W/tcc.txt)"
echo "== windows of prompt agents"; ps -axo comm | grep -iE "UserNotificationCenter|SecurityAgent|universalAccessAuth" | sort | uniq -c
echo "== power"; pmset -g cap; pmset -g; pmset -g log | grep -E " (Sleep|Wake|DarkWake|Notification) " | tail -12
pkill -x EvProbe; pkill -x Normal; pkill -f $W/ ; true
