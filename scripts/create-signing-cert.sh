#!/bin/bash
# Creates the self-signed code-signing identity used for limited-beta builds, in the login
# keychain of this Mac. Free, valid only for signing; it does not make Gatekeeper trust the app.
# Keeping the same identity across versions lets macOS treat a new version as the same app.
#
#   scripts/create-signing-cert.sh            create it if missing (idempotent)
#
# Env: RSVP_SIGNING_IDENTITY (default "RSVP Clipboard Beta Signing"), RSVP_SIGNING_DAYS (default 3650).
# The private key never leaves the keychain except as a temporary, randomly locked .p12 that is deleted.
set -euo pipefail

IDENTITY="${RSVP_SIGNING_IDENTITY:-RSVP Clipboard Beta Signing}"
DAYS="${RSVP_SIGNING_DAYS:-3650}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$IDENTITY" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "Signing certificate \"$IDENTITY\" already exists; nothing to do."
  exit 0
fi

umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rsvp-signing.XXXXXX")"
cleanup() {
  local file
  for file in key.pem cert.pem identity.p12 openssl.cnf; do
    [ -f "${WORK:?}/$file" ] && /bin/rm -P "${WORK:?}/$file"
  done
  rmdir "${WORK:?}"
}
trap cleanup EXIT

cat > "$WORK/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days "$DAYS" \
  -config "$WORK/openssl.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
PASSWORD="$(openssl rand -hex 24)"
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$IDENTITY" \
  -out "$WORK/identity.p12" -passout "pass:$PASSWORD"

# -T lets codesign use the key without a dialog on every build.
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null

echo "Created signing certificate \"$IDENTITY\" (valid $DAYS days) in the login keychain."
echo "SHA-1: $(openssl x509 -in "$WORK/cert.pem" -noout -fingerprint -sha1 | cut -d= -f2)"
