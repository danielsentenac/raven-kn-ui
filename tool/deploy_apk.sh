#!/bin/bash
# Put the APK built by tool/build_apk.sh where the phones download it:
#   tool/deploy_apk.sh [host:directory]
# The APK is checked against tool/apk_signer.sha256 before it is sent, the APK it
# replaces is kept on this machine (~/.local/share/raven_kn_apk) under the name of
# its build number and key, and the copy on the server is read back and compared.
set -euo pipefail
cd "$(dirname "$0")/.."
dest=${1:-olserver134:/virgoDev/TomcatApp/v0r1p3/3/webapps/Raven-kn-gui}
host=${dest%%:*} dir=${dest#*:}
apk=build/app/outputs/flutter-apk/app-release.apk
[ -f "$apk" ] || { echo "no $apk: run tool/build_apk.sh" >&2; exit 1; }
sdk=$(grep -h '^sdk.dir=' android/local.properties | cut -d= -f2)
signer=$(ls "$sdk"/build-tools/*/apksigner | tail -1)
aapt=$(ls "$sdk"/build-tools/*/aapt2 | tail -1)
digest() { "$signer" verify --print-certs "$1" | sed -n 's/^Signer #1 certificate SHA-256 digest: //p'; }
build() { "$aapt" dump badging "$1" | sed -n "s/^package: .* versionCode='\([0-9]*\)'.*/\1/p"; }
want=$(cat tool/apk_signer.sha256)
got=$(digest "$apk")
if [ "$got" != "$want" ]; then
    echo "REFUSED: $apk is signed with another key ($got), not sent." >&2
    echo "Do NOT change tool/apk_signer.sha256 to make this pass (README.md, Signing key)." >&2
    exit 1
fi
keep=${RAVEN_KN_APK_ARCHIVE:-$HOME/.local/share/raven_kn_apk}
mkdir -p "$keep"
previous=
if scp -q "$dest/raven-kn-gui.apk" "$keep/previous.apk" 2>/dev/null; then
    previous="$keep/raven-kn-gui-$(build "$keep/previous.apk")-key-$(digest "$keep/previous.apk" | cut -c1-8).apk"
    mv "$keep/previous.apk" "$previous"
    echo "APK replaced on the server kept here: $previous"
fi
# Beside the served APK and renamed, so that a download never gets half a file. The
# quota of the server may not hold two APKs: then the served one is written over.
if scp -q "$apk" "$dest/raven-kn-gui.apk.new" 2>/dev/null; then
    ssh "$host" "chmod 644 '$dir/raven-kn-gui.apk.new' && mv '$dir/raven-kn-gui.apk.new' '$dir/raven-kn-gui.apk'"
else
    echo "no room for a second APK on $host (quota -s there): writing over the served one"
    ssh "$host" "rm -f '$dir/raven-kn-gui.apk.new'"
    scp -q "$apk" "$dest/raven-kn-gui.apk" && ssh "$host" "chmod 644 '$dir/raven-kn-gui.apk'" || {
        echo "FAILED: $dest/raven-kn-gui.apk is incomplete.${previous:+ Put back $previous}" >&2; exit 1; }
fi
[ "$(ssh "$host" "sha256sum < '$dir/raven-kn-gui.apk'")" = "$(sha256sum < "$apk")" ] ||
    { echo "the copy on $host differs from $apk" >&2; exit 1; }
echo "deployed to $dest/raven-kn-gui.apk: build number $(build "$apk"), key $(echo "$got" | cut -c1-8)"
