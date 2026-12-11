#!/bin/zsh
# Day-to-day loop: build, then replace the copy in /Applications and restart it. No disk image, no
# uninstalling. Signed with the same certificate as releases, so macOS keeps the microphone,
# Accessibility and live-text permissions across rebuilds. Disk images are only for releases (make-dmg.sh).
set -euo pipefail
cd "${0:A:h}"
./package.sh
osascript -e 'tell application id "app.yaptype.mac" to quit' 2>/dev/null || true
for _ in {1..20}; do pgrep -x yaptype >/dev/null || break; sleep 0.25; done
pkill -x yaptype 2>/dev/null || true
rm -rf /Applications/yaptype.app
ditto dist/yaptype.app /Applications/yaptype.app
# Right after the copy, macOS may not have registered it yet (error -600): try again for a moment.
for _ in {1..10}; do open -g /Applications/yaptype.app 2>/dev/null && break; sleep 0.5; done
sleep 3
tail -3 ~/Library/Logs/yaptype.log
