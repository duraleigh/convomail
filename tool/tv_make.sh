#!/bin/bash
# Makes Précis for a television (the screensaver app in tv/). Runs inside
# Ubuntu (WSL), where the Android tools live.
#
#   From Windows:  wsl.exe -d Ubuntu -- bash /mnt/c/Users/clay/Projects/convomail/tool/tv_make.sh
#
# It is a small plain-Java app with no outside packages, made with the same
# Gradle and Android plugin the phone app uses and with the internet off
# (--offline), so the make fetches nothing. The finished file is put in the
# Windows copy at build/android/PrecisTV.apk.
set -u
WIN=/mnt/c/Users/clay/Projects/convomail
WORK="$HOME/projects/precis-tv-make"
LOG="$HOME/projects/precis-tv-make.log"
source "$HOME/opt/android-env.sh"
exec > "$LOG" 2>&1
echo "started $(date)"
mkdir -p "$WORK"
rsync -a --delete --exclude .gradle --exclude build --exclude app/build --exclude local.properties "$WIN/tv/" "$WORK/" || { echo "COPY FAILED"; echo MAKE-DONE; exit 1; }
# One copy of the typeface and of the icon: the phone app's.
mkdir -p "$WORK/app/src/main/assets"
cp "$WIN/assets/fonts/GoogleSans.ttf" "$WORK/app/src/main/assets/GoogleSans.ttf" || { echo "NO FONT"; echo MAKE-DONE; exit 1; }
for d in "$WIN"/android/app/src/main/res/mipmap-*; do
  mkdir -p "$WORK/app/src/main/res/$(basename "$d")"
  cp "$d/ic_launcher.png" "$WORK/app/src/main/res/$(basename "$d")/ic_launcher.png"
done
echo "sdk.dir=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}" > "$WORK/local.properties"
GRADLE=$(ls -d "$HOME"/.gradle/wrapper/dists/gradle-9.3.1-all/*/gradle-9.3.1/bin/gradle 2>/dev/null | head -1)
[ -x "$GRADLE" ] || { echo "NO GRADLE 9.3.1 (make the phone app once first)"; echo MAKE-DONE; exit 1; }
cd "$WORK" || exit 1
OUT="app/build/outputs/apk/release/app-release.apk"
rm -f "$OUT" "$WIN/build/android/PrecisTV.apk"
echo "=== make starts $(date)"
"$GRADLE" --offline --no-daemon -q :app:assembleRelease 2>&1 | grep -v '^\s*$' | tail -60
CODE="${PIPESTATUS[0]}"
echo "=== make exit: $CODE at $(date)"
if [ "$CODE" = "0" ] && [ -f "$OUT" ]; then
  mkdir -p "$WIN/build/android"
  cp "$OUT" "$WIN/build/android/PrecisTV.apk"
  ls -la "$WIN/build/android/PrecisTV.apk"
  echo "MADE"
else
  echo "NOT-MADE"
fi
echo MAKE-DONE
