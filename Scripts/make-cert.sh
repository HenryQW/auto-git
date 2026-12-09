#!/bin/bash
# Makes the self-signed code-signing identity in the login keychain. The identity lives in 1Password, so every Mac and
# every new keychain signs as the same app and macOS keeps its permissions:
#   - the item exists in 1Password: import it;
#   - it does not: make a new identity, save it to 1Password, then import it.
# `--replace` first deletes the local identity (certificate, key and trust), for one that was never saved.
# 1Password: `op` with the desktop app integration. The account and vault come from ~/.config/app-signing.env
# (OP_ACCOUNT, OP_VAULT), one file for all of the user's apps, so the public repo names neither.
set -euo pipefail

NAME="Auto Git Self-Signed"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
ITEM="Auto Git code signing certificate"
CONFIG="$HOME/.config/app-signing.env"
# System LibreSSL: its default p12 encryption is readable by `security import`.
OPENSSL=/usr/bin/openssl

# shellcheck source=/dev/null
[ -f "$CONFIG" ] && . "$CONFIG"
: "${OP_VAULT:?set OP_VAULT (and OP_ACCOUNT when op has several accounts) in $CONFIG}"
op_args=(--vault "$OP_VAULT")
[ -n "${OP_ACCOUNT:-}" ] && op_args+=(--account "$OP_ACCOUNT")
ref() { echo "op://$OP_VAULT/$ITEM/$1"; }
op_read() { op read ${OP_ACCOUNT:+--account "$OP_ACCOUNT"} "$@"; }

has_identity() { security find-identity -v -p codesigning | grep -F "\"$NAME\"" >/dev/null; }

if ! op vault get "$OP_VAULT" ${OP_ACCOUNT:+--account "$OP_ACCOUNT"} >/dev/null; then
    echo "error: op cannot read vault '$OP_VAULT'. Turn on 1Password > Settings > Developer > Integrate with 1Password CLI." >&2
    exit 1
fi
saved=false
op item get "$ITEM" "${op_args[@]}" >/dev/null 2>&1 && saved=true

if [ "${1:-}" = "--replace" ]; then
    if $saved; then
        echo "error: '$ITEM' is in 1Password; --replace would drop the identity that other Macs use." >&2
        exit 1
    fi
    security delete-identity -c "$NAME" -t "$KEYCHAIN" 2>/dev/null || true
fi

if has_identity; then
    $saved && { echo "Identity '$NAME' already exists and is in 1Password."; exit 0; }
    echo "error: identity '$NAME' exists here but not in 1Password, so no other Mac can sign as this app." >&2
    echo "Rerun with --replace to make a new one and save it (only when nothing you need is signed with the old one)." >&2
    exit 1
fi
# A cancelled trust step leaves an untrusted copy; a rerun would make a second one.
if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "error: certificate '$NAME' exists but is not valid for code signing." >&2
    echo "Delete the '$NAME' certificate and key in Keychain Access (login keychain), then rerun." >&2
    exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export P12_PASS

if $saved; then
    echo "Importing '$NAME' from 1Password."
    op_read --out-file "$tmp/id.p12" "$(ref p12)" >/dev/null
    # By ID: op names the field with the password purpose "password", whatever its label.
    P12_PASS=$(op_read "$(ref password)")
    "$OPENSSL" pkcs12 -in "$tmp/id.p12" -nokeys -passin env:P12_PASS -out "$tmp/cert.pem"
else
    P12_PASS=$("$OPENSSL" rand -hex 16)
    "$OPENSSL" req -x509 -newkey rsa:2048 -days 3650 -nodes \
        -subj "/CN=$NAME" \
        -addext "keyUsage=critical,digitalSignature" \
        -addext "extendedKeyUsage=critical,codeSigning" \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem"
    "$OPENSSL" pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
        -name "$NAME" -out "$tmp/id.p12" -passout env:P12_PASS
    # Saved before the import: an identity that 1Password does not hold is the one this script refuses.
    # The password goes in a template on stdin (hex, so it needs no escaping), never in an argument.
    printf '{"title":"%s","category":"PASSWORD","fields":[{"id":"password","type":"CONCEALED","purpose":"PASSWORD","label":"p12 password","value":"%s"}]}' \
        "$ITEM" "$P12_PASS" | op item create "${op_args[@]}" - "p12[file]=$tmp/id.p12" >/dev/null
    echo "Saved '$ITEM' to 1Password (vault $OP_VAULT)."
fi

# codesign may use the key without a prompt, so builds run unattended. Accepted risk: any process of this user can
# also sign as the app.
security import "$tmp/id.p12" -k "$KEYCHAIN" -P "$P12_PASS" -T /usr/bin/codesign

echo "About to trust the certificate for code signing in $KEYCHAIN."
echo "macOS will ask for your login password."
security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$tmp/cert.pem"

if ! has_identity; then
    echo "error: identity '$NAME' is not listed after import" >&2
    exit 1
fi
echo "Identity '$NAME' is ready."
