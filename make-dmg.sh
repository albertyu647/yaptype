#!/bin/zsh
# Build dist/yaptype-<version>.dmg from dist/yaptype.app (run ./package.sh first). Opening it shows one window:
# yaptype, an arrow, and the Applications folder to drag it onto (layout: dmg-settings.py, background:
# art/dmg-background.svg). Opening the app straight from the disk image works too: setup offers to move it.
# The window is laid out by dmgbuild (github.com/dmgbuild/dmgbuild), which writes Finder's settings directly
# instead of scripting Finder. It's installed into .build/ on first run.
set -euo pipefail
cd "${0:A:h}"
VERSION=${VERSION:-1.0.3}
[[ -d dist/yaptype.app ]] || { echo "run ./package.sh first"; exit 1; }
VENV=.build/dmgbuild-venv
[[ -x $VENV/bin/dmgbuild ]] || { python3 -m venv $VENV && $VENV/bin/pip install -q "dmgbuild==2.0.0"; }
OUT="dist/yaptype-$VERSION.dmg"
rm -f "$OUT"
$VENV/bin/dmgbuild -s dmg-settings.py -D app=dist/yaptype.app yaptype "$OUT" >/dev/null
echo "built $OUT ($(du -h "$OUT" | cut -f1))"
