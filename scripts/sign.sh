#!/bin/bash
# Signs the finished app and sends it to the private install page. Runs on GitHub's Mac.
set -euo pipefail

stop() { echo "::warning::$1"; exit 1; }

if [[ -z "${SIGN_CERT:-}" || -z "${SIGN_PROFILE:-}" || -z "${SIGN_PASSWORD:-}" ]]; then
  echo "::notice::No install link yet: SIGN_CERT, SIGN_PROFILE and SIGN_PASSWORD aren't all in the secrets."
  exit 0
fi

WORK=$(mktemp -d)
KEYCHAIN="$WORK/sign.keychain-db"
trap 'security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT

# Copying on an iPhone can add line breaks, so those are dropped first.
printf %s "$SIGN_CERT" | tr -d '[:space:]' | base64 -D > "$WORK/cert.p12" 2>/dev/null || stop "SIGN_CERT wasn't copied in full."
printf %s "$SIGN_PROFILE" | tr -d '[:space:]' | base64 -D > "$WORK/app.mobileprovision" 2>/dev/null || stop "SIGN_PROFILE wasn't copied in full."

security cms -D -i "$WORK/app.mobileprovision" -o "$WORK/profile.plist" 2>/dev/null || stop "SIGN_PROFILE can't be read. Copy it again."
/usr/libexec/PlistBuddy -x -c "Print :Entitlements" "$WORK/profile.plist" > "$WORK/entitlements.plist"
ENDS=$(plutil -extract ExpirationDate raw "$WORK/profile.plist")
[[ "$ENDS" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]] || stop "The certificate's profile has expired."

KEYCHAIN_PASSWORD=$(openssl rand -hex 16)
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -t 3600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$WORK/cert.p12" -k "$KEYCHAIN" -f pkcs12 -P "$SIGN_PASSWORD" -T /usr/bin/codesign >/dev/null 2>&1 \
  || stop "The certificate didn't open. Check SIGN_PASSWORD, then SIGN_CERT."
security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null 2>&1
security list-keychains -d user -s "$KEYCHAIN" login.keychain-db
IDENTITY=$(security find-identity -p codesigning "$KEYCHAIN" | grep -oE '[0-9A-F]{40}' | head -n 1 || true)
[[ -n "$IDENTITY" ]] || stop "There's no signing certificate in SIGN_CERT."

cp -R build/ipa/Payload "$WORK/Payload"
APP=$(find "$WORK/Payload" -maxdepth 1 -name '*.app' | head -n 1)
cp "$WORK/app.mobileprovision" "$APP/embedded.mobileprovision"
if [[ -d "$APP/Frameworks" ]]; then
  find "$APP/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0 \
    | xargs -0 -I {} codesign --force --sign "$IDENTITY" --keychain "$KEYCHAIN" {} >/dev/null 2>&1
fi
codesign --force --sign "$IDENTITY" --keychain "$KEYCHAIN" --entitlements "$WORK/entitlements.plist" --generate-entitlement-der "$APP" >/dev/null 2>&1 \
  || stop "The app didn't sign."
codesign --verify --deep --strict "$APP" >/dev/null 2>&1 || stop "The signed app didn't pass its check."
(cd "$WORK" && zip -qry app.ipa Payload)

PASS=$(curl -fsS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=https://estheticsbykel.com" | jq -r .value)
echo "::add-mask::$PASS"
curl -fsS --retry 3 -o /dev/null -X POST -H "Authorization: Bearer $PASS" -H "Content-Type: application/octet-stream" \
  --data-binary @"$WORK/app.ipa" "https://estheticsbykel.com/api/app-build?version=$VERSION" \
  || stop "The signed app didn't reach the website."
echo "Signed version $VERSION is ready to install."
