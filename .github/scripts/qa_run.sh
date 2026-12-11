#!/usr/bin/env bash
# qa_run.sh eco|collector : install, sign in with the review account, crawl.
set -u
APP="$1"; export PATH="$HOME/.maestro/bin:$PATH"; mkdir -p qa
if [ "$APP" = eco ]; then PKG=com.binlink.eco; U="$DEMO_ECO_USER"; P="$DEMO_ECO_PASS"
else PKG=com.binlink.collector; U="$DEMO_COLLECTOR_USER"; P="$DEMO_COLLECTOR_PASS"; fi
adb install -r app.apk
# let the launcher finish starting so it does not freeze mid-test
sleep 45; adb shell input keyevent KEYCODE_HOME; sleep 5
adb emu geo fix -0.1870 5.6037
adb shell settings put global window_animation_scale 0
for i in 1 2 3; do
  maestro test ".maestro/qa/login_$APP.yaml" -e EMAIL="$U" -e PASS="$P" --debug-output qa/maestro && break
  echo "sign-in attempt $i failed, retrying"; sleep 20
done
adb logcat -c
(adb logcat -v time > qa/logcat.txt &)
python3 -u .github/scripts/qa_crawl.py "$PKG" qa/shots 3 | tee qa/report.txt
adb logcat -d -b crash > qa/crashes.txt
grep -c . qa/crashes.txt || true
exit 0
