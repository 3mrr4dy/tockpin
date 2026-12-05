#!/bin/zsh
set -eu
cd "${0:A:h}/.."
mkdir -p build/DeskTempo.iconset build/Tockpin.app/Contents/Resources
xcrun swiftc -module-cache-path build/ModuleCache Tools/MakeIcon.swift -o build/make-icon
./build/make-icon Resources/Brand/Tockpin.svg build/icon-master.png
for size in 16 32 128 256 512; do
  /usr/bin/sips -z $size $size build/icon-master.png --out "build/DeskTempo.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size*2))
  /usr/bin/sips -z $double $double build/icon-master.png --out "build/DeskTempo.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
python3 Tools/PackIcon.py build/DeskTempo.iconset build/Tockpin.app/Contents/Resources/DeskTempo.icns
