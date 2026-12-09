#!/bin/sh
# install-verify.sh <app bundle> <bundle id> [--relaunch] [--signer "<name>"] [--default <key>[=<value>]]...
# The state of the installed app in one line, after `make install-app`:
#   version=<v> signer=<name or adhoc> pid=<n or none> [<key>=<value or unset>]...
# --relaunch          quit the running app, then open the installed one in the background. Only when the user does
#                     not work in the app: a relaunch interrupts them.
# --signer "<name>"   fail when another identity signed the app (an ad hoc build loses the macOS permissions).
# --default <key>     show this user default of the app; with =<value>, fail when it has another value.
# Exit: 0 as expected, 1 an expectation failed (the line ends with what), 2 wrong use or no such app.
set -u
[ $# -ge 2 ] || { echo "usage: install-verify.sh <app bundle> <bundle id> [--relaunch] [--signer <name>] [--default <key>[=<value>]]..." >&2; exit 2; }
app=$1; id=$2; shift 2
[ -d "$app" ] || { echo "no app bundle: $app" >&2; exit 2; }
app=$(cd "$app" && pwd -P)
relaunch=0; want_signer=""; defaults_list=""
while [ $# -gt 0 ]; do
  case "$1" in
    --relaunch) relaunch=1 ;;
    --signer) want_signer=${2:?--signer needs a name}; shift ;;
    --default) defaults_list="$defaults_list ${2:?--default needs a key}"; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done
# The newest process of this bundle. The command must start with the bundle path: the awk of this line has the path
# as an argument too.
running() { ps -axo pid=,command= | awk -v p="$app/Contents/MacOS/" 'index(substr($0, index($0, $2)), p) == 1 {print $1}' | tail -1; }
wait_until() { i=0; while ! "$@" && [ $i -lt 100 ]; do i=$((i + 1)); sleep 0.1; done; }
is_gone() { [ -z "$(running)" ]; }
is_up() { [ -n "$(running)" ]; }

if [ "$relaunch" = 1 ]; then
  if is_up; then osascript -e "tell application id \"$id\" to quit" > /dev/null 2>&1; wait_until is_gone; fi
  open -g "$app"; wait_until is_up
fi

wrong=""
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist" 2> /dev/null || echo unknown)
signer=$(codesign -dvv "$app" 2>&1 | awk -F= '/^Authority=/ {print $2; exit}')
signer=${signer:-adhoc}
[ -z "$want_signer" ] || [ "$signer" = "$want_signer" ] || wrong="$wrong signer"
pid=$(running)
[ "$relaunch" = 0 ] || [ -n "$pid" ] || wrong="$wrong pid"
line="version=$version signer=$signer pid=${pid:-none}"
for item in $defaults_list; do
  key=${item%%=*}
  value=$(defaults read "$id" "$key" 2> /dev/null || echo unset)
  line="$line $key=$value"
  case "$item" in *=*) [ "$value" = "${item#*=}" ] || wrong="$wrong $key" ;; esac
done
[ -z "$wrong" ] || { echo "$line WRONG:$wrong"; exit 1; }
echo "$line"
