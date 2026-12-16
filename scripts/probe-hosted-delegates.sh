#!/bin/bash
set -euo pipefail

app=$(cd "${1:?usage: $0 <probe Berth.app> <output folder>}" && pwd)
out=${2:?usage: $0 <probe Berth.app> <output folder>}
app_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")
[[ "$app_id" == dev.gustaf.berth.delegate-probe* ]]
mkdir -p "$out"
out=$(cd "$out" && pwd)
fixture=$(cd "$(dirname "$0")/.." && pwd)/Fixtures/hosted-delegate.rb
probe_home=$(mktemp -d /private/tmp/bdh.XXXXXX)
hosts="/tmp/${probe_home##*/}/Library/Application Support/$app_id/hosts"
runner="$app/Contents/MacOS"
cleanup() {
  for socket in "$hosts"/*.sock; do
    [[ -S "$socket" ]] || continue
    short=$(basename "$socket" .sock)
    "$runner/berth-host" close "$hosts" "$short" || true
  done
}
trap cleanup EXIT
mkdir -p "$probe_home"/{fixture,.claude,.codex}
mkdir -p "$probe_home"/fixture/{parent,parent-missing,delivered,takeover,cancelled,orphan,queued,finished,running,missing,unclaimed}

run() {
  local phase=$1 timeout=${2:-170} code=0
  env -i PATH=/usr/bin:/bin CFFIXED_USER_HOME="$probe_home" CODEX_HOME="$probe_home/.codex" \
    /usr/bin/perl -e 'alarm shift; exec @ARGV' "$timeout" "$runner/Berth" -snapshot "$out/$phase.png" -snapshotHost "delegates-$phase" \
    -snapshotHostedDelegatesFolder "$probe_home/fixture" -snapshotHostedDelegatesScript "$fixture" \
    -snapshotControlDirectory "$probe_home/control" -controlEnabled YES -keepsSessionsRunning YES \
    -codexEnabled YES -antigravityEnabled NO -languageServersEnabled NO -reviewEnabled NO -conversationEnabled YES -unloadIdleSessionsAfter 0 \
    > "$out/$phase.log" 2>&1 || code=$?
  grep -E 'PASS|FAIL' "$out/$phase.log" || true
  return "$code"
}

run start
unclaimed=$(/usr/bin/ruby -rjson -e 'puts JSON.parse(File.read(ARGV.fetch(0))).fetch("unclaimed")' "$probe_home/fixture/ids.json")
if ! "$runner/berth-host" probe "$hosts" "$unclaimed"; then
  echo "FAIL unclaimed fixture host did not survive app quit"
  exit 1
fi
touch "$probe_home/fixture"/{release-finished,exit-missing,exit-parent-missing}
for ((attempt=0; attempt<50; attempt++)); do
  [[ ! -f "$probe_home/fixture/finished-finished" ]] || break
  sleep 0.1
done
if [[ ! -f "$probe_home/fixture/finished-finished" ]]; then
  echo "FAIL fixture did not finish between app launches"
  exit 1
fi
echo "PASS fixture finished while Berth was closed"

run resume
run verify

cleanup
for ((attempt=0; attempt<60; attempt++)); do
  compgen -G "$hosts/*.sock" > /dev/null || break
  sleep 0.1
done
if compgen -G "$hosts/*.sock" > /dev/null; then
  echo "FAIL fixture hosts did not shut down before the reboot probe"
  exit 1
fi

result=0
run reboot || result=$?
if run quit 9 && grep -q '^requesting quit with a stuck wake submission' "$out/quit.log"; then
  echo "PASS quit completes with a stuck wake submission"
else
  echo "FAIL quit did not complete with a stuck wake submission"
  result=1
fi
exit "$result"
