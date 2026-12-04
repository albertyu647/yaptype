#!/bin/zsh
# Build yaptype.app into dist/. Releases are signed with yaptype's own certificate (kept outside the repo,
# in $SIGNING_DIR). Without it, the app is signed ad-hoc: it runs the same, but macOS asks for the
# permissions again after every rebuild.
set -euo pipefail
cd "${0:A:h}"

# A stable signing identity: macOS keys Microphone, Accessibility and Input Monitoring grants to the
# certificate, so rebuilds keep them. An ad-hoc signature changes with every build and loses them.
SIGNING_DIR=${SIGNING_DIR:-$HOME/.yaptype-signing}
SIGN_ID=${SIGN_ID:-52A79BC6EF0B89642F072B97ED6E767360045424}
VERSION=${VERSION:-1.0.1}
KC="$SIGNING_DIR/yaptype.keychain-db"
if [[ -f "$KC" && -f "$SIGNING_DIR/keychain.pass" ]] && security unlock-keychain -p "$(cat "$SIGNING_DIR/keychain.pass")" "$KC" 2>/dev/null \
   && security find-identity -p codesigning "$KC" | grep -q "$SIGN_ID"; then
  # codesign only finds identities in keychains on the search list, so add this keychain
  # just while signing and put the list back exactly as it was afterwards.
  ORIG_KCS=("${(@f)$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')}")
  restore_kcs() { security list-keychains -d user -s "${ORIG_KCS[@]}"; }
  trap restore_kcs EXIT
  sign() {
    security list-keychains -d user -s "${ORIG_KCS[@]}" "$KC"
    codesign --force --sign "$SIGN_ID" --keychain "$KC" "$@"
    restore_kcs
  }
else
  echo "warning: signing identity missing, signing ad-hoc (permissions will need granting again)"
  sign() { codesign --force --sign - "$@"; }
fi

swift build -c release --product yaptype
swift build -c release --product YapTypeIM

# YapTypeIM: the input method that writes live text into fields. It ships inside yaptype.app and is copied to
# ~/Library/Input Methods when setup reaches "Try it" (or you turn on "Show words in the text box").
IM=dist/YapTypeIM.app
rm -rf "$IM"
mkdir -p "$IM/Contents/MacOS"
cp .build/release/YapTypeIM "$IM/Contents/MacOS/YapTypeIM"
cat > "$IM/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>yaptype live text</string>
  <key>CFBundleDisplayName</key><string>yaptype live text</string>
  <key>CFBundleIdentifier</key><string>app.yaptype.inputmethod</string>
  <key>CFBundleExecutable</key><string>YapTypeIM</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>LSBackgroundOnly</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>ComponentInvisibleInSystemUI</key><true/>
  <key>InputMethodConnectionName</key><string>app.yaptype.inputmethod_Connection</string>
  <key>InputMethodServerControllerClass</key><string>YapTypeIMController</string>
  <key>InputMethodType</key><string>palette</string>
  <key>TISInputSourceID</key><string>app.yaptype.inputmethod</string>
  <key>TISIntendedLanguage</key><string>en</string>
</dict>
</plist>
PLIST
sign "$IM"

APP=dist/yaptype.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/yaptype "$APP/Contents/MacOS/yaptype"
cp art/yaptype.icns "$APP/Contents/Resources/yaptype.icns"
cp -R .build/release/*.bundle "$APP/Contents/Resources/" 2>/dev/null || true
cp -R "$IM" "$APP/Contents/Resources/YapTypeIM.app"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>yaptype</string>
  <key>CFBundleDisplayName</key><string>yaptype</string>
  <key>CFBundleIconFile</key><string>yaptype</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
  <key>CFBundleIdentifier</key><string>app.yaptype.mac</string>
  <key>CFBundleExecutable</key><string>yaptype</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>yaptype listens only while you hold your talk key, and turns what you say into text on this Mac.</string>
</dict>
</plist>
PLIST

sign --deep "$APP"
echo "built $APP"
