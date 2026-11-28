#!/usr/bin/env bash
# Restore binary files committed as base64 text (*.b64).
#
# Why: the GitHub upload channel available here is text-only (UTF-8), so the
# 38 binary files of this project (gradle-wrapper.jar, launcher icons,
# assets/ringtone.wav, android/app/src/main/res/raw/ringtone_default.mp3,
# plus the 28 PNG drawables of the vendored flutter_callkit_incoming
# plugin under plugins/) are stored as *.b64 text next to their real paths.
# Run this from the repo root after checkout, before `flutter pub get` /
# `flutter build`. CI runs it automatically (see .github/workflows/build-apk.yml).
# It is idempotent and verifies nothing secret: the decoded bytes are exactly
# the committed files (round-trip md5-checked when created).
# After a successful decode the .b64 source is DELETED: the 5 launcher icons
# live under android/app/src/main/res/mipmap-*, and Android's resource merger
# rejects any file there whose name does not end with .xml or .png — leaving
# ic_launcher.png.b64 in place fails :app:mergeReleaseResources. (CI-only:
# do not run this in the source tree — there the *.b64 files are the
# committed form; in CI the checkout has only the *.b64 files.)
set -euo pipefail
cd "$(dirname "$0")/.."
count=0
while IFS= read -r -d '' f; do
  base64 -d "$f" > "${f%.b64}"
  rm -f "$f"
  count=$((count + 1))
done < <(find . -name '*.b64' -type f -print0)
echo "restored $count binary file(s)"
