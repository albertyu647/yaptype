#!/bin/zsh
# Build dist/yaptype-<version>.dmg from dist/yaptype.app (run ./package.sh first): the app plus a
# shortcut to Applications. Opening the app from the disk image works too: setup offers to move it.
set -euo pipefail
cd "${0:A:h}"
VERSION=${VERSION:-1.0.1}
[[ -d dist/yaptype.app ]] || { echo "run ./package.sh first"; exit 1; }
STAGE=$(mktemp -d)
WORK=$(mktemp -d)
trap 'rm -rf "$STAGE" "$WORK"' EXIT
cp -R dist/yaptype.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp art/yaptype.icns "$STAGE/.VolumeIcon.icns"
OUT="dist/yaptype-$VERSION.dmg"
rm -f "$OUT"
hdiutil create -quiet -volname "yaptype" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
# Give the mounted disk the yaptype icon.
MNT=$(hdiutil attach -nobrowse -noverify -noautoopen "$WORK/rw.dmg" | awk -F'\t' '/\/Volumes\//{print $NF}')
if command -v SetFile >/dev/null; then SetFile -a C "$MNT"; fi
hdiutil detach -quiet "$MNT"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$OUT"
echo "built $OUT ($(du -h "$OUT" | cut -f1))"
