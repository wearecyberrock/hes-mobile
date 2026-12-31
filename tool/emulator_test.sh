#!/bin/bash
# Runs the phone test inside HES itself on a connected Android and reads the result from Android's log.
# `flutter test` waits forever when the app dies at launch; this says so within seconds, with the reason.
APK=${1:-build/app/outputs/flutter-apk/app-debug.apk}
PKG=com.assimilis.hes OUT=emulator-out LIMIT=${LIMIT:-900}
mkdir -p $OUT; LOG=$OUT/android.log

end() { # result, message
  adb exec-out screencap -p > $OUT/screen.png
  sleep 2; kill $READER 2>/dev/null
  grep -E "flutter *:|I/flutter|AndroidRuntime|DEBUG +:|libc +:|am_crash|has died" $LOG | tail -150
  echo; echo "== $2"; exit $1
}

adb install -r -t -g "$APK" || { echo "== HES did not install"; exit 1; }
adb logcat -c; adb logcat -v time > $LOG & READER=$!
adb shell am start -W -n $PKG/.MainActivity
gone=0
for ((s = 0; s < LIMIT; s += 3)); do
  sleep 3
  grep -q "flutter.*All tests passed!" $LOG && end 0 "PASSED after ${s}s: HES starts and every page opens"
  grep -q "flutter.*Some tests failed" $LOG && end 1 "FAILED: read the lines above"
  grep -q "Process: $PKG" $LOG && end 1 "HES CRASHED: read AndroidRuntime above"
  if adb shell pidof $PKG > /dev/null; then gone=0; else gone=$((gone + 1)); fi
  [ $gone -ge 4 ] && end 1 "HES IS NOT RUNNING ANY MORE: read the lines above"
done
end 1 "NO RESULT in ${LIMIT}s. Last page: $(grep -o 'PAGE [a-z_]*' $LOG | tail -1)"
