#!/usr/bin/env bash
# Test of Scripts/install-verify.sh on a small ad hoc signed bundle: bash Scripts/install-verify-test.sh
# It starts no app. It prints only a failure.
set -u
verify="$(cd "$(dirname "$0")" && pwd)/install-verify.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail=0
app="$tmp/Fake.app"; id=com.example.install-verify-test
mkdir -p "$app/Contents/MacOS"
cp /usr/bin/true "$app/Contents/MacOS/Fake"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Fake</string>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleShortVersionString</key><string>1.2.3</string>
</dict></plist>
PLIST
codesign --force -s - -i "$id" "$app" 2> /dev/null || { echo "FAIL cannot sign the test bundle"; exit 1; }

# expect <name> <want exit> <want output> <arguments...>
expect() {
  local name=$1 code=$2 want=$3; shift 3
  local got; got=$(sh "$verify" "$@" 2>&1); local rc=$?
  if [ "$rc" != "$code" ] || [ "$got" != "$want" ]; then
    echo "FAIL $name: exit $rc, '$got' (want exit $code, '$want')"; fail=1
  fi
}
expect "the state in one line" 0 "version=1.2.3 signer=adhoc pid=none" "$app" "$id"
expect "another signer" 1 "version=1.2.3 signer=adhoc pid=none WRONG: signer" "$app" "$id" --signer "Fake Self-Signed"
expect "a default that is not set" 1 "version=1.2.3 signer=adhoc pid=none on=unset WRONG: on" "$app" "$id" --default on=1
expect "a default that is only shown" 0 "version=1.2.3 signer=adhoc pid=none on=unset" "$app" "$id" --default on
expect "no such app" 2 "no app bundle: $tmp/None.app" "$tmp/None.app" "$id"
expect "an unknown argument" 2 "unknown argument: --restart" "$app" "$id" --restart

[ "$fail" = 0 ] && echo "install-verify-test: 6 cases pass"
exit "$fail"
