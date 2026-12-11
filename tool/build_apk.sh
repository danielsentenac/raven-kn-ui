#!/bin/bash
# Build the Android APK as an update of the installed applications:
#   tool/build_apk.sh            build/app/outputs/flutter-apk/app-release.apk
# Android installs an APK over the application, keeping its settings and its copy
# of the logbook, only when it is signed with the same key and its build number is
# not lower. So the build number is the date and hour (UTC), and the key must be the
# one of tool/apk_signer.sha256: Gradle refuses to build with another one
# (android/app/build.gradle.kts), and the APK is checked again here.
# tool/apk_signer.sha256 is never changed to make a build pass: see "Signing key"
# in README.md.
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
    echo "Installed applications could not be updated with it. This build read the wrong keystore:" >&2
    echo "give it the one of tool/apk_signer.sha256 in android/key.properties." >&2
    echo "Do NOT change tool/apk_signer.sha256 to make this pass (README.md, Signing key)." >&2
    mv "$apk" "$apk.wrong-key"
    exit 1
fi
aapt=$(ls "$sdk"/build-tools/*/aapt2 | tail -1)
echo "signed with the expected key; $("$aapt" dump badging "$apk" | sed -n "s/^package: name='\([^']*\)' versionCode='\([0-9]*\)' versionName='\([^']*\)'.*/\1, version \3, build number \2/p")"
