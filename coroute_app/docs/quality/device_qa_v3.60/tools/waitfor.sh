#!/bin/bash
# waitfor.sh "label" [timeout_s]: polls the UI tree until label appears; prints elapsed seconds
S=$(cd "$(dirname "$0")" && pwd)
t0=$(date +%s.%N); end=$(( $(date +%s) + ${2:-40} ))
while [ $(date +%s) -lt $end ]; do
  if $S/qa.sh ui | grep -qi "$1"; then python -c "print('found \"$1\" after %.1fs' % ($(date +%s.%N)-$t0))"; exit 0; fi
  sleep 0.5
done; echo "TIMEOUT waiting for $1"; exit 1
