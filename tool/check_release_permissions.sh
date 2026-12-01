#!/usr/bin/env bash
# Fails if the release APK can access the internet.
# Usage: tool/check_release_permissions.sh [path/to/app-release.apk]
set -euo pipefail
APK="${1:-build/app/outputs/flutter-apk/app-release.apk}"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
AAPT="$(ls -d "$SDK"/build-tools/*/ | sort -V | tail -1)aapt"
if "$AAPT" dump permissions "$APK" | grep -q "android.permission.INTERNET"; then
  echo "FAIL: $APK requests android.permission.INTERNET" >&2
  exit 1
fi
echo "OK: $APK has no INTERNET permission"
