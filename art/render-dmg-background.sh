#!/bin/zsh
# Render art/dmg-background.svg to dmg-background.png (640x400) and dmg-background@2x.png (1280x800) with
# headless Chrome. make-dmg.sh combines the two into one Retina-ready background.
set -euo pipefail
cd "${0:A:h}"
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
print -r -- "<!doctype html><html><body style=\"margin:0\">$(<dmg-background.svg)</body></html>" > "$TMP/bg.html"
for scale in 1 2; do
  out=dmg-background.png; [[ $scale == 2 ]] && out=dmg-background@2x.png
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=$scale \
    --window-size=640,400 --screenshot="$PWD/$out" "file://$TMP/bg.html" 2>/dev/null
  sips -g pixelWidth -g pixelHeight "$out" | tail -2 | tr -s ' ' | tr '\n' ' '; echo "$out"
done
