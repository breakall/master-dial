#!/bin/zsh
set -euo pipefail

swift build -c release

app_dir="$PWD/.build/Master Dial.app"
mkdir -p "$app_dir/Contents/MacOS"
cp .build/release/MasterDial "$app_dir/Contents/MacOS/MasterDial"
cp Resources/Info.plist "$app_dir/Contents/Info.plist"
codesign --force --sign - "$app_dir"

echo "$app_dir"
