#!/bin/bash
# v3.62 QA helper for emulator-5556 (emulator-5554 is kept for the v3.61 hand-off).
#   bash tool/qa/emu.sh shot NAME        screenshot (1/3 size) -> $QA_OUT/NAME.png  (needs python + Pillow)
#   bash tool/qa/emu.sh ui               list on-screen texts / buttons with their centre (x, y) (works on FLAG_SECURE screens)
#   bash tool/qa/emu.sh tap X Y | text "a%sb" | key 4 | swipe X1 Y1 X2 Y2
#   bash tool/qa/emu.sh font 1.3         phone text size (1.0 / 1.15 / 1.3)
# Screenshot coordinates x3 = tap coordinates.
export MSYS_NO_PATHCONV=1
A="${ADB:-$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe}"; D="-s ${EMU:-emulator-5556}"
OUT="${QA_OUT:-${TMP:-/tmp}/coroute_qa}"; mkdir -p "$OUT"
case "$1" in
  tap) "$A" $D shell input tap "$2" "$3";;
  text) "$A" $D shell input text "$2";;
  key) "$A" $D shell input keyevent "$2";;
  swipe) "$A" $D shell input swipe "$2" "$3" "$4" "$5" "${6:-300}";;
  font) "$A" $D shell settings put system font_scale "$2";;
  shot) "$A" $D exec-out screencap -p > "$OUT/$2.png"; python -c "from PIL import Image;im=Image.open(r'$OUT/$2.png');im.resize((im.width//3,im.height//3)).save(r'$OUT/$2.png')"; echo "$OUT/$2.png";;
  ui) "$A" $D shell uiautomator dump //sdcard/ui.xml >/dev/null 2>&1
      "$A" $D exec-out cat //sdcard/ui.xml | python -c "
import sys,re
x=sys.stdin.read()
for m in re.finditer(r'<node [^>]*>',x):
  n=m.group(0); t=re.search(r' text=\"([^\"]*)\"',n); d=re.search(r'content-desc=\"([^\"]*)\"',n)
  t=(t.group(1) if t else '') or (d.group(1) if d else '')
  b=re.search(r'bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"',n)
  if b and (t or 'EditText' in n):
    x1,y1,x2,y2=map(int,b.groups()); print(((x1+x2)//2,(y1+y2)//2),'C' if 'clickable=\"true\"' in n else ' ',t[:90].replace('&#10;',' | '),'EDIT' if 'EditText' in n else '')
";;
  *) sed -n 2,8p "$0";;
esac
