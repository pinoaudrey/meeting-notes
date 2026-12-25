#!/bin/bash
# Builds Next Meeting.app into build/ from the SwiftPM release binary.
#
#   ./make-app.sh                            the app to install
#   ./make-app.sh --record-check             adds the --record-check mode, for a test run only
#   ./make-app.sh --allow-bundle-id-signing  signs without the local certificate (weaker)
set -euo pipefail
cd "$(dirname "$0")"

RECORD_CHECK=0
ALLOW_BUNDLE_ID_SIGNING=0
for arg in "$@"; do
  case "$arg" in
    --record-check) RECORD_CHECK=1 ;;
    --allow-bundle-id-signing) ALLOW_BUNDLE_ID_SIGNING=1 ;;
    *) echo "Unknown option: $arg. Use --record-check or --allow-bundle-id-signing." >&2; exit 2 ;;
  esac
done
IDENTITY="${NEXT_MEETING_SIGNING_IDENTITY:-Next Meeting Local}"

# The check build gets its own name and bundle id, so its grants stay apart
# from the app's: while it is on disk, any local program could start it and
# record. Delete it after the check.
if [ "$RECORD_CHECK" = 1 ]; then
  NAME="Next Meeting Check"
  BUNDLE_ID="local.next-meeting-recorder.check"
else
  NAME="Next Meeting"
  BUNDLE_ID="local.next-meeting-recorder"
fi

if [ "$RECORD_CHECK" = 1 ]; then
  swift build -c release -Xswiftc -DRECORD_CHECK
else
  swift build -c release
fi

APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
cp .build/release/NextMeeting "$APP/Contents/MacOS/NextMeeting"
# actool turns the .icon into Assets.car (the macOS 26+ glass icon) plus an
# AppIcon.icns fallback for older systems.
xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" \
  --platform macosx --minimum-deployment-target 14.2 --app-icon AppIcon \
  --output-partial-info-plist build/icon-partial.plist >/dev/null

# Notification Center caches the app icon until the build number changes, so
# every build gets a new one.
BUILD_NUMBER=$(date +%s)

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>NextMeeting</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>NSUserNotificationAlertStyle</key><string>alert</string>
  <key>LSMinimumSystemVersion</key><string>14.2</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>Next Meeting shows your next event in the menu bar and reminds you a minute before it starts.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>Next Meeting records your voice when you press Record. The audio stays on this Mac.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>Next Meeting records all sound your Mac plays while you record, such as the other side of a call. The audio stays on this Mac.</string>
</dict>
</plist>
PLIST

# A stable local certificate keeps the Calendar, Microphone, and System
# Audio grants across rebuilds, and no other code can match it without the
# private key. An ad-hoc signature that requires only the bundle id also
# keeps the grants, but any app that claims this id inherits them.
# Records how the last build of this bundle id was signed. Grants made to
# an ad-hoc build keep its weak check after a certificate build, so the
# switch to the certificate must reset them.
SIGNING_MODE_FILE="build/.signing-mode-$BUNDLE_ID"
LAST_SIGNING_MODE=$(cat "$SIGNING_MODE_FILE" 2>/dev/null || echo "unknown")
if security find-identity -v -p codesigning | grep -qF "\"$IDENTITY\""; then
  codesign --force -s "$IDENTITY" "$APP"
  echo cert > "$SIGNING_MODE_FILE"
  if [ "$LAST_SIGNING_MODE" != cert ]; then
    echo "The last build was not signed with \"$IDENTITY\". Before you open this one, run:"
    echo "  tccutil reset All $BUNDLE_ID"
    echo "Old grants keep the weaker signature check until you reset them."
  fi
elif [ "$ALLOW_BUNDLE_ID_SIGNING" = 1 ]; then
  echo "warning: signed without \"$IDENTITY\". Any app with this bundle id gets its mic and system audio access." >&2
  codesign --force -s - -r="designated => identifier \"$BUNDLE_ID\"" "$APP"
  echo adhoc > "$SIGNING_MODE_FILE"
else
  cat >&2 <<EOF
No code-signing certificate named "$IDENTITY" is in your keychain. Create it once:
  1. Open Keychain Access. Choose Keychain Access > Certificate Assistant > Create a Certificate.
  2. Name: $IDENTITY. Identity Type: Self Signed Root. Certificate Type: Code Signing. Click Create.
  3. Double-click the new certificate. Under Trust, set Code Signing to Always Trust.
  4. Run ./make-app.sh again. When codesign asks to use the key, Allow is the safest
     choice. Always Allow stops the prompt, but then any program you run can sign as Next Meeting.
  5. Before you open the new build, run: tccutil reset All $BUNDLE_ID
     Old grants keep the old, weaker signature check until you reset them.
     macOS then asks for Calendar, Microphone, and System Audio access once more.
To build now with the weaker bundle-id signature, run: ./make-app.sh --allow-bundle-id-signing
EOF
  exit 1
fi
if [ "$RECORD_CHECK" = 1 ]; then
  echo "This build has --record-check. After the check, reset its grants, then delete it"
  echo "(tccutil finds the bundle id only while the app exists):"
  echo "  tccutil reset All $BUNDLE_ID"
  echo "  rm -rf \"$APP\""
fi
echo "Built $APP"
