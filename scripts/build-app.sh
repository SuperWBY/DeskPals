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

# Apple Development / Developer ID identities are trusted → listed by `find-identity -v`.
# Self-signed local certs are often CSSMERR_TP_NOT_TRUSTED and only show without `-v`.
list_codesigning_identities() {
  # Merge both views; dedupe later via grep/sed.
  {
    security find-identity -v -p codesigning 2>/dev/null || true
    security find-identity -p codesigning 2>/dev/null || true
  }
}

has_local_signing_identity() {
  # Must NOT require -v: untrusted self-signed certs are omitted from the valid (-v) list.
  security find-identity -p codesigning 2>/dev/null | grep -Fq "\"$LOCAL_IDENTITY_NAME\""
}

pick_openssl() {
  # Prefer Apple LibreSSL: Homebrew OpenSSL 3+/4 PKCS12 defaults break `security import`.
  if [[ -x /usr/bin/openssl ]]; then
    echo /usr/bin/openssl
    return 0
  fi
  if command -v openssl >/dev/null 2>&1; then
    command -v openssl
    return 0
  fi
  return 1
}

openssl_is_libressl() {
  local bin="$1"
  "$bin" version 2>/dev/null | grep -qi 'LibreSSL'
}

resolve_codesign_identity() {
  if [[ -n "${DESKPALS_CODESIGN_IDENTITY:-}" ]]; then
    echo "$DESKPALS_CODESIGN_IDENTITY"
    return 0
  fi

  local identities
  identities="$(list_codesigning_identities)"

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

  if has_local_signing_identity; then
    echo "$LOCAL_IDENTITY_NAME"
    return 0
  fi

  ensure_local_signing_identity >&2
  echo "$LOCAL_IDENTITY_NAME"
}

ensure_local_signing_identity() {
  if has_local_signing_identity; then
    return 0
  fi

  local openssl_bin
  if ! openssl_bin="$(pick_openssl)"; then
    echo "Error: need openssl to create local signing cert \"$LOCAL_IDENTITY_NAME\"." >&2
    echo "Install openssl, or set DESKPALS_CODESIGN_IDENTITY to an existing codesigning identity." >&2
    exit 1
  fi

  echo "Creating one-time local codesigning certificate: $LOCAL_IDENTITY_NAME"
  echo "Using openssl: $openssl_bin ($("$openssl_bin" version 2>/dev/null || true))"

  local tmpdir
  tmpdir="$(mktemp -d /tmp/deskpals-codesign.XXXXXX)"
  # Explicit cleanup — avoid `trap ... RETURN` + `set -u` unbound $tmpdir when the trap
  # fires again later from resolve_codesign_identity's call stack.
  cleanup_tmpdir() {
    rm -rf "${tmpdir:-}"
  }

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

  "$openssl_bin" req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout "$tmpdir/key.pem" \
    -out "$tmpdir/cert.pem" \
    -config "$tmpdir/cert.cnf" \
    -extensions codesign_ext >/dev/null 2>&1

  # Non-empty temp password required; empty PKCS12 passwords break macOS Security import.
  local p12_pass="deskpals-local-p12"
  local pkcs12_args=(
    pkcs12 -export
    -inkey "$tmpdir/key.pem"
    -in "$tmpdir/cert.pem"
    -out "$tmpdir/cert.p12"
    -name "$LOCAL_IDENTITY_NAME"
    -passout "pass:${p12_pass}"
  )
  # Homebrew OpenSSL 3+/4 needs legacy PBEs for `security import` compatibility.
  if ! openssl_is_libressl "$openssl_bin"; then
    if "$openssl_bin" pkcs12 -help 2>&1 | grep -q -- '-legacy'; then
      pkcs12_args+=(-legacy)
    else
      pkcs12_args+=(-keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1)
    fi
  fi
  "$openssl_bin" "${pkcs12_args[@]}" >/dev/null 2>&1

  local keychain="${HOME}/Library/Keychains/login.keychain-db"
  if [[ ! -f "$keychain" ]]; then
    keychain="${HOME}/Library/Keychains/login.keychain"
  fi

  # Allow codesign to use the private key without a GUI prompt on each build.
  if ! security import "$tmpdir/cert.p12" -k "$keychain" -P "$p12_pass" -A \
      -T /usr/bin/codesign -T /usr/bin/security >/dev/null; then
    cleanup_tmpdir
    echo "Error: security import failed for \"$LOCAL_IDENTITY_NAME\"." >&2
    echo "See README「稳定代码签名」section for manual setup." >&2
    exit 1
  fi
  # Best-effort: mark the key as usable by codesign partitions (may no-op without keychain password).
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$keychain" >/dev/null 2>&1 || true

  cleanup_tmpdir

  if ! has_local_signing_identity; then
    echo "Error: failed to install \"$LOCAL_IDENTITY_NAME\" into the login keychain." >&2
    echo "See README「稳定代码签名」section for manual setup." >&2
    exit 1
  fi

  echo "Installed \"$LOCAL_IDENTITY_NAME\". Rebuilds will reuse this identity so Keychain ACL stays stable."
  echo "Note: self-signed certs may show as untrusted in Keychain Access; codesign still works."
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
