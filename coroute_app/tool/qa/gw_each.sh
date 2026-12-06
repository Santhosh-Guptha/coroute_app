#!/bin/bash
# v3.62 QA helper: the whole gateway suite, each test file alone with a 300 s timeout, 3 at a time.
# (`npm test` with --test-concurrency=4 can hang on this PC.) Usage, from coroute_app:
#   bash tool/qa/gw_each.sh /tmp/gw_each.txt     -> one line per file "exit= pass= fail=", then DONE
# A failing file's full output goes to <out>.<file>.log.
cd "$(dirname "$0")/../../gateway" || exit 1
OUT="${1:-/tmp/gw_each.txt}"; : > "$OUT"
ls test/*.test.js | xargs -P 3 -I{} bash -c 'r=$(timeout 300 node --test {} 2>&1); c=$?; p=$(echo "$r" | grep -E "^ℹ pass" | grep -oE "[0-9]+"); f=$(echo "$r" | grep -E "^ℹ fail" | grep -oE "[0-9]+"); echo "{} exit=$c pass=$p fail=$f" >> "'"$OUT"'"; if [ "$c" != 0 ]; then echo "$r" > "'"$OUT"'.$(basename {}).log"; fi'
echo DONE >> "$OUT"
grep -c "exit=0" "$OUT" | xargs echo "files passed:"; grep -v "exit=0" "$OUT" | grep -v DONE
