#!/bin/sh
# The Core lives in a web view, which widget tests cannot draw. This renders the same assets/core/core.html in Chrome
# with the test player's data, for screens_test.dart to show in its place. Usage: stills.sh <folder with hud.json>
set -e
out=$1
chrome=${CHROME:-$(command -v google-chrome || command -v chromium)}
page=assets/core/shot.html
trap 'rm -f "$page"' EXIT
{ cat assets/core/core.html; printf '<script>addEventListener("load",function(){setTimeout(function(){hesGraph(%s)},200)})</script>' "$(cat "$out/hud.json")"; } > "$page"
where=$(pwd -W 2>/dev/null || pwd)
shot() {
  "$chrome" --headless=new --no-sandbox --hide-scrollbars --use-angle=swiftshader --enable-unsafe-swiftshader --allow-file-access-from-files \
    --force-device-scale-factor=2.75 --window-size="$2" --virtual-time-budget=6000 --screenshot="$out/$1.png" "file:///${where#/}/$page"
}
shot core-home 500,470
shot core-tab 500,220
