#!/bin/bash
# The user runs this one time (and again only to set the secrets again). It needs `make cert` first.
#   - The Sparkle EdDSA key: from the 1Password item "Auto Git Sparkle EdDSA key" (field "private key") when it exists,
#     else a new key (generate_keys, in the login keychain) that it saves there first.
#   - Writes the public key into Packaging/Info.plist (SUPublicEDKey) when it is not there yet.
#   - Sets the GitHub secrets SPARKLE_ED_PRIVATE_KEY, SIGNING_CERTIFICATE_P12 and SIGNING_CERTIFICATE_PASSWORD from
#     1Password. Secrets go on stdin, never as an argument, and are never printed.
# 1Password: as make-cert.sh, the account and vault come from ~/.config/app-signing.env. Read the concealed field by
# its ID, `password`: op names a field with the password purpose "password", whatever label the template gives it.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="HenryQW/auto-git"
SPARKLE_ACCOUNT="com.henryqw.auto-git" # generate_keys keychain account: one key for each app
KEY_ITEM="Auto Git Sparkle EdDSA key"
CERT_ITEM="Auto Git code signing certificate"
CONFIG="$HOME/.config/app-signing.env"
BIN=.build/artifacts/sparkle/Sparkle/bin
PLIST=Packaging/Info.plist

# shellcheck source=/dev/null
[ -f "$CONFIG" ] && . "$CONFIG"
: "${OP_VAULT:?set OP_VAULT (and OP_ACCOUNT when op has several accounts) in $CONFIG}"
op_args=(--vault "$OP_VAULT")
[ -n "${OP_ACCOUNT:-}" ] && op_args+=(--account "$OP_ACCOUNT")
op_read() { op read ${OP_ACCOUNT:+--account "$OP_ACCOUNT"} "$@"; }

if ! op vault get "$OP_VAULT" ${OP_ACCOUNT:+--account "$OP_ACCOUNT"} >/dev/null; then
    echo "error: op cannot read vault '$OP_VAULT'. Turn on 1Password > Settings > Developer > Integrate with 1Password CLI." >&2
    exit 1
fi
op item get "$CERT_ITEM" "${op_args[@]}" >/dev/null 2>&1 || { echo "error: no '$CERT_ITEM' in 1Password: run make cert first." >&2; exit 1; }
[ -x "$BIN/generate_keys" ] || swift package resolve >/dev/null

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if op item get "$KEY_ITEM" "${op_args[@]}" >/dev/null 2>&1; then
    echo "Using '$KEY_ITEM' from 1Password."
    op_read --out-file "$tmp/key" "op://$OP_VAULT/$KEY_ITEM/password" >/dev/null
    # The keychain needs the key only to print its public half.
    "$BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p >/dev/null 2>&1 || "$BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -f "$tmp/key"
else
    # Makes the key, or keeps the one that the keychain already has for this account.
    "$BIN/generate_keys" --account "$SPARKLE_ACCOUNT" >/dev/null
    "$BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -x "$tmp/key"
    # The key is base64, so it needs no escaping in the template on stdin.
    printf '{"title":"%s","category":"PASSWORD","fields":[{"id":"password","type":"CONCEALED","purpose":"PASSWORD","label":"private key","value":"%s"}]}' \
        "$KEY_ITEM" "$(cat "$tmp/key")" | op item create "${op_args[@]}" - >/dev/null
    echo "Saved '$KEY_ITEM' to 1Password (vault $OP_VAULT)."
fi

public=$("$BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p)
current=$(plutil -extract SUPublicEDKey raw "$PLIST" 2>/dev/null || true)
if [ -z "$current" ]; then
    plutil -insert SUPublicEDKey -string "$public" "$PLIST"
    echo "Wrote SUPublicEDKey to $PLIST: commit it."
elif [ "$current" != "$public" ]; then
    echo "error: SUPublicEDKey in $PLIST is not the public half of '$KEY_ITEM'; installed copies would refuse updates." >&2
    exit 1
fi

# Read everything before the first secret changes: a failed read in a pipe would still set an empty secret.
op_read --out-file "$tmp/id.p12" "op://$OP_VAULT/$CERT_ITEM/p12" >/dev/null
op_read "op://$OP_VAULT/$CERT_ITEM/password" > "$tmp/p12pass"
[ -s "$tmp/key" ] && [ -s "$tmp/id.p12" ] && [ -s "$tmp/p12pass" ] || { echo "error: an empty value from 1Password" >&2; exit 1; }
gh secret set SPARKLE_ED_PRIVATE_KEY -R "$REPO" < "$tmp/key"
base64 < "$tmp/id.p12" | tr -d '\n' | gh secret set SIGNING_CERTIFICATE_P12 -R "$REPO"
gh secret set SIGNING_CERTIFICATE_PASSWORD -R "$REPO" < "$tmp/p12pass"
echo "Set SPARKLE_ED_PRIVATE_KEY, SIGNING_CERTIFICATE_P12 and SIGNING_CERTIFICATE_PASSWORD on $REPO."
