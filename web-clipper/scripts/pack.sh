#!/usr/bin/env bash
# The zip the Chrome Web Store, Firefox Add-ons and Edge Add-ons take: the
# extension's files and nothing else (no README, no scripts, no dist).
#
# One line of the manifest differs from the one Safari gets: the
# `nativeMessaging` permission. Safari needs it listed to let the extension ask
# the app that carries it for the session (ext.js, askHostApp); Chrome and
# Firefox never use it, and there it would be a permission asked of every
# member for nothing — in Chrome, one that disables the extension until they
# accept it again. The package is made from a copy with it taken out.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(grep -m1 '"version"' manifest.json | sed -E 's/.*"([0-9.]+)".*/\1/')
mkdir -p dist
out="$PWD/dist/maurice-clipper-$version.zip"
rm -f "$out"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp -R manifest.json _locales icons ./*.js ./*.html ./*.css "$stage"/
sed -i '' -E 's/, *"nativeMessaging"//' "$stage/manifest.json"
if grep -q nativeMessaging "$stage/manifest.json"; then
  echo "✗ nativeMessaging is still in the packaged manifest" >&2
  exit 1
fi
grep -q nativeMessaging manifest.json || {
  echo "✗ manifest.json no longer lists nativeMessaging: Safari cannot read the app's session without it" >&2
  exit 1
}

(cd "$stage" && zip -qr "$out" .)
echo "dist/maurice-clipper-$version.zip"
