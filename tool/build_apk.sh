#!/bin/bash
# Build the Android APK as an update of the installed applications:
#   tool/build_apk.sh            build/app/outputs/flutter-apk/app-release.apk
# Android installs an APK over the application, keeping its settings and its copy
# of the logbook, only when it is signed with the same key and its build number is
# not lower. So the build number is the date and hour (UTC), and the APK is refused
# here when its signing key is not the one of tool/apk_signer.sha256.
set -euo pipefail
cd "$(dirname "$0")/.."
flutter build apk --release --build-number "$(date -u +%y%m%d%H)"
apk=build/app/outputs/flutter-apk/app-release.apk
sdk=$(grep -h '^sdk.dir=' android/local.properties | cut -d= -f2)
signer=$(ls "$sdk"/build-tools/*/apksigner | tail -1)
got=$("$signer" verify --print-certs "$apk" | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')
want=$(cat tool/apk_signer.sha256)
if [ "$got" != "$want" ]; then
    echo "REFUSED: $apk is signed with another key ($got)." >&2
    echo "Installed applications could not be updated with it: they would have to be removed," >&2
    echo "and their settings with them. Set android/key.properties to the key of tool/apk_signer.sha256." >&2
    mv "$apk" "$apk.wrong-key"
    exit 1
fi
aapt=$(ls "$sdk"/build-tools/*/aapt2 | tail -1)
echo "signed with the expected key; $("$aapt" dump badging "$apk" | sed -n "s/^package: name='\([^']*\)' versionCode='\([0-9]*\)' versionName='\([^']*\)'.*/\1, version \3, build number \2/p")"
