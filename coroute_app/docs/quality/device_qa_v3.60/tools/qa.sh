#!/bin/bash
# Device QA helper. usage: qa.sh ui | shot NAME | tap X Y | tapt "label" | back | swipe x1 y1 x2 y2 | key CODE
export MSYS_NO_PATHCONV=1
ADB="$LOCALAPPDATA/Android/Sdk/platform-tools/adb"
Q=/c/Users/santhosh/Documents/antigravity/wise-chandrasekhar/.claude/worktrees/mobile-app-audit-optimize-01d5c8/coroute_app/docs/quality/device_qa_v3.60
dump(){ "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; "$ADB" exec-out cat /sdcard/ui.xml; }
case "$1" in
 ui) dump | python -c "
import sys,re
for m in re.finditer(r'<node [^>]*>',sys.stdin.read()):
  n=m.group(0); t=(re.search(r' text=\"([^\"]*)\"',n) or [0,''])[1]; d=(re.search(r'content-desc=\"([^\"]*)\"',n) or [0,''])[1]
  b=re.search(r'bounds=\"([^\"]*)\"',n).group(1); c='C' if 'clickable=\"true\"' in n else ' '
  if t or d: print(c,b,(t or d).replace('&#10;',' | ')[:90])
";;
 shot) "$ADB" exec-out screencap -p > "$Q/shots/$2.png"; echo "$Q/shots/$2.png";;
 tap) "$ADB" shell input tap $2 $3;;
 tapt) dump | python -c "
import sys,re
want=sys.argv[1].lower()
for m in re.finditer(r'<node [^>]*>',sys.stdin.read()):
  n=m.group(0); lab=((re.search(r' text=\"([^\"]*)\"',n) or [0,''])[1]+' '+(re.search(r'content-desc=\"([^\"]*)\"',n) or [0,''])[1]).lower()
  if want in lab:
    x1,y1,x2,y2=map(int,re.findall(r'\d+',re.search(r'bounds=\"([^\"]*)\"',n).group(1))); print((x1+x2)//2,(y1+y2)//2); break
" "$2" | { read x y; [ -n "$x" ] && "$ADB" shell input tap $x $y && echo "tapped $x $y" || echo "NOT FOUND: $2"; };;
 back) "$ADB" shell input keyevent 4;;
 swipe) "$ADB" shell input swipe $2 $3 $4 $5 ${6:-350};;
 key) "$ADB" shell input keyevent $2;;
esac
