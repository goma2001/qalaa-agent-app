#!/usr/bin/env bash
# Restore binary files committed as base64 text (*.b64).
#
# Why: the GitHub upload channel available here is text-only (UTF-8), so the
# 7 binary files of this project (gradle-wrapper.jar, 5 launcher icons,
# assets/ringtone.wav) are stored as *.b64 text next to their real paths.
# Run this from the repo root after checkout, before `flutter pub get` /
# `flutter build`. CI runs it automatically (see .github/workflows/build-apk.yml).
# It is idempotent and verifies nothing secret: the decoded bytes are exactly
# the committed files (round-trip md5-checked when created).
set -euo pipefail
cd "$(dirname "$0")/.."
count=0
while IFS= read -r -d '' f; do
  base64 -d "$f" > "${f%.b64}"
  count=$((count + 1))
done < <(find . -name '*.b64' -type f -print0)
echo "restored $count binary file(s)"
