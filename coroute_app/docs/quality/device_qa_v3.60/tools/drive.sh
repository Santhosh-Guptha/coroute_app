#!/bin/bash
# Simulated ride for device QA: moves the test location north from Bengaluru. usage: drive.sh SECONDS [START_LAT] [START_LNG] [STEP_DEG]
export MSYS_NO_PATHCONV=1
ADB="$LOCALAPPDATA/Android/Sdk/platform-tools/adb"
N=${1:-120}; LAT=${2:-12.9716}; LNG=${3:-77.5946}; STEP=${4:-0.00012}
for i in $(seq 0 $N); do
  la=$(python -c "print(round($LAT+$i*$STEP,6))"); ln=$(python -c "import math; print(round($LNG+0.00002*math.sin($i/15),6))")
  for pr in gps fused; do "$ADB" shell cmd location providers set-test-provider-location $pr --location $la,$ln --accuracy 5 >/dev/null 2>&1; done
  echo "$i $la $ln" > /tmp/drive_pos
  sleep 0.6
done
