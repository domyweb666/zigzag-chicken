#!/usr/bin/env bash
# 匯出 iOS 前裝好 AdMob 的 iPhone 檔，並啟用外掛。只在打包用的複本跑，不要在平常的專案資料夾跑：
# 啟用後外掛會改 project.godot。
# 用法：bash tools/ios/install_admob.sh <解開的 ios-template 資料夾>
set -euo pipefail
SRC="${1:?要給 ios-template 解開後的資料夾}"
mkdir -p addons/admob/ios/bin addons/admob/android/bin build
touch build/.gdignore
cp -R "$SRC"/. addons/admob/ios/bin/
# 有這兩個檔，外掛就不會自己上網下載
for p in ios android; do echo 'const VERSION := "5.1.0"' > "addons/admob/$p/bin/package.gd"; done
if ! grep -q '^\[editor_plugins\]' project.godot; then
  printf '\n[editor_plugins]\n\nenabled=PackedStringArray("res://addons/admob/plugin.cfg")\n' >> project.godot
fi
