#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="DeskPals"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
LOCAL_IDENTITY_NAME="DeskPals Local Signing"
# Keep this stable across rebuilds so Keychain ACLs keep matching.
BUNDLE_ID="com.superwby.deskpals"

resolve_codesign_identity() {
  if [[ -n "${DESKPALS_CODESIGN_IDENTITY:-}" ]]; then
    echo "$DESKPALS_CODESIGN_IDENTITY"
    return 0
  fi

  local identities
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

  # Prefer a real Apple identity when available (Development / Developer ID / Distribution).
  local preferred
  preferred="$(printf '%s\n' "$identities" | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -n 1)"
  if [[ -z "$preferred" ]]; then
    preferred="$(printf '%s\n' "$identities" | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n 1)"
  fi
  if [[ -z "$preferred" ]]; then
    preferred="$(printf '%s\n' "$identities" | sed -n 's/.*"\(Apple Distribution:[^"]*\)".*/\1/p' | head -n 1)"
  fi
  if [[ -n "$preferred" ]]; then
    echo "$preferred"
    return 0
  fi

  if printf '%s\n' "$identities" | grep -Fq "\"$LOCAL_IDENTITY_NAME\""; then
    echo "$LOCAL_IDENTITY_NAME"
    return 0
  fi

  ensure_local_signing_identity >&2
  echo "$LOCAL_IDENTITY_NAME"
}

ensure_local_signing_identity() {
  if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$LOCAL_IDENTITY_NAME\""; then
    return 0
  fi

  if ! command -v openssl >/dev/null 2>&1; then
    echo "Error: need openssl to create local signing cert \"$LOCAL_IDENTITY_NAME\"." >&2
    echo "Install openssl, or set DESKPALS_CODESIGN_IDENTITY to an existing codesigning identity." >&2
    exit 1
  fi

  echo "Creating one-time local codesigning certificate: $LOCAL_IDENTITY_NAME"
  local tmpdir
  tmpdir="$(mktemp -d /tmp/deskpals-codesign.XXXXXX)"
  trap 'rm -rf "$tmpdir"' RETURN

  cat > "$tmpdir/cert.cnf" <<EOF
[req]
distinguished_name = req_dn
x509_extensions = codesign_ext
prompt = no

[req_dn]
CN = ${LOCAL_IDENTITY_NAME}
O = DeskPals Local
C = CN

[codesign_ext]
basicConstraints = CA:FALSE
keyUsage = digitalSignature
extendedKeyUsage = codeSigning
subjectKeyIdentifier = hash
EOF

  openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout "$tmpdir/key.pem" \
    -out "$tmpdir/cert.pem" \
    -config "$tmpdir/cert.cnf" \
    -extensions codesign_ext >/dev/null 2>&1

  # Empty passphrase export; import into the default login keychain for codesign use.
  openssl pkcs12 -export \
    -inkey "$tmpdir/key.pem" \
    -in "$tmpdir/cert.pem" \
    -out "$tmpdir/cert.p12" \
    -name "$LOCAL_IDENTITY_NAME" \
    -passout pass: >/dev/null 2>&1

  local keychain="${HOME}/Library/Keychains/login.keychain-db"
  if [[ ! -f "$keychain" ]]; then
    keychain="${HOME}/Library/Keychains/login.keychain"
  fi

  # Allow codesign to use the private key without a GUI prompt on each build.
  security import "$tmpdir/cert.p12" -k "$keychain" -P "" -A -T /usr/bin/codesign -T /usr/bin/security >/dev/null
  # Best-effort: mark the key as usable by codesign partitions (may no-op without keychain password).
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$keychain" >/dev/null 2>&1 || true

  if ! security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$LOCAL_IDENTITY_NAME\""; then
    echo "Error: failed to install \"$LOCAL_IDENTITY_NAME\" into the login keychain." >&2
    echo "See README「稳定代码签名」section for manual setup." >&2
    exit 1
  fi

  echo "Installed \"$LOCAL_IDENTITY_NAME\". Rebuilds will reuse this identity so Keychain ACL stays stable."
}

echo "[1/4] Building Release binary..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "[2/4] Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR/PetPacks"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

# Copy all .petpack bundles
cp -R "$ROOT_DIR/Resources/PetPacks/"* "$RESOURCES_DIR/PetPacks/"

cat > "$CONTENTS_DIR/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>DeskPals</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DeskPals</string>
    <key>CFBundleDisplayName</key>
    <string>DeskPals</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

IDENTITY="$(resolve_codesign_identity)"
echo "[3/4] Signing $APP_BUNDLE with identity: $IDENTITY"
# Stable designated requirement across rebuilds (avoid ad-hoc `-` which rotates identity each build).
# No --options runtime here: local/dev certs are not notarized; hardened runtime would block Keychain.
codesign --force --deep --sign "$IDENTITY" "$APP_BUNDLE"

echo "[4/4] Verifying signature & petpacks..."
codesign -v --strict "$APP_BUNDLE"
codesign -dv --verbose=2 "$APP_BUNDLE" 2>&1 | sed -n 's/^Authority=/  Authority=/p; s/^Identifier=/  Identifier=/p; s/^Signature=/  Signature=/p' || true
ls -1 "$RESOURCES_DIR/PetPacks"
echo "Done! App bundle ready at: $APP_BUNDLE"
echo "Tip: set DESKPALS_CODESIGN_IDENTITY=\"Your Name (TEAMID)\" to pin a specific Apple cert."
