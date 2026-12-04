#!/bin/zsh
# Pull every log of the last game run off the device, in one go, into build/game-logs/<date>-<name>/.
#   prep/pull-game-logs.sh ["what you saw"]   (the folder is named after the game in the logs)
# Run it after each game, before starting the next one: a Windows game's own log (Unity's Player.log, Unreal's
# Saved/Logs) is rewritten by its next start. MACSHACK_DEVICE picks the device (default: the first paired iPad,
# else iPhone). It ends MacShack Play (madeira-log.txt is cut short if copied while Play writes it) and restarts
# MacShack once to copy the game's AppData out of Steam's library, which devicectl cannot reach.
set -u
root=${0:A:h:h}
out="$root/build/game-logs/$(date +%Y%m%d-%H%M%S)-pulling"
mkdir -p "$out/host" "$out/play" "$out/appdata" "$out/crashes"
[[ -n ${1:-} ]] && print -r -- "$1" > "$out/what-you-saw.txt"

dev=${MACSHACK_DEVICE:-$(xcrun devicectl list devices 2>/dev/null | /usr/bin/grep -E 'available \(paired\)|connected' | /usr/bin/grep -i -m1 ipad | awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9A-F]{8}-/){print $i; exit}}')}
[[ -z $dev ]] && dev=$(xcrun devicectl list devices 2>/dev/null | /usr/bin/grep -m1 'available (paired)' | awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9A-F]{8}-/){print $i; exit}}')
[[ -z $dev ]] && { echo "no paired device available"; exit 1; }
# Every device step is retried: over Wi-Fi a call can drop ("socket was closed unexpectedly").
dc() { local cmd=$1 sub=$2 i; shift 2; for i in 1 2 3; do
  xcrun devicectl device $cmd $sub --device "$dev" "$@" >/dev/null 2>>"$out/pull-errors.txt" && return 0; sleep 3; done; return 1; }
playpid() { local i p; for i in 1 2 3; do
  p=$(xcrun devicectl device info processes --device "$dev" 2>/dev/null) && break; sleep 3; done
  print -r -- "$p" | /usr/bin/grep 'MacShackPlay.app/' | awk '{print $1}' | head -1; }
# MacShack's bundle id: MACSHACK_BUNDLE_ID, else Signing.local.xcconfig's, else Signing.xcconfig's (as prep/devsync.py).
app=${MACSHACK_BUNDLE_ID:-$(sed -n 's/^MACSHACK_BUNDLE_ID *= *//p' "$root/Signing.local.xcconfig" "$root/Signing.xcconfig" 2>/dev/null | head -1)}
from() { dc copy from --domain-type appDataContainer --domain-identifier "$1" --source "$2" --destination "$3"; }

# End Play so its logs are complete.
pid=$(playpid)
if [[ -n $pid ]]; then
  dc process terminate --pid "$pid"; sleep 3
  if [[ -n $(playpid) ]]; then echo "WARNING: MacShack Play is still running: its logs may be cut short"; else echo "ended MacShack Play (pid $pid)"; fi
fi

from $app.play Documents/Logs "$out/play"
from $app.play Documents/madeira-log.txt "$out/play/madeira-log.txt"
from $app Documents/Logs "$out/host"
rm -rf "$out/host/copied" "$out/play/not-started"   # an earlier --copy-out; a game binary Play kept

# madeira-log.txt appends across runs: keep from the last engine start.
if [[ -f $out/play/madeira-log.txt ]]; then
  start=$(/usr/bin/grep -a -n 'wineserver\] starting init' "$out/play/madeira-log.txt" | tail -1 | cut -d: -f1)
  [[ -n $start ]] && tail -n +"$start" "$out/play/madeira-log.txt" > "$out/play/madeira-last-run.txt"
  rm "$out/play/madeira-log.txt"
fi

# A Steam Windows game: its AppData (Unity's LocalLow/<company>/<game>/Player.log, Unreal's Local/<game>/Saved/Logs).
appid=$(/usr/bin/grep -a -o -m1 'appid = [0-9]*' "$out/host/play-run.txt" 2>/dev/null | awk '{print $3}')
if [[ -n $appid ]] && /usr/bin/grep -q '\.exe' "$out/host/play-run.txt"; then
  dc process launch --terminate-existing $app -- --copy-out "../compatdata/$appid/pfx/drive_c/users/steamuser/AppData"
  sleep 12
  from $app Documents/Logs/copied "$out/appdata"
  echo "copied AppData of Steam app $appid (MacShack was restarted: open Big Picture again)"
fi

# Name the folder after the game that ran: the exe's folder (Windows) or the game's name in Play's report.
game=$(/usr/bin/grep -a -m1 -o 'steamapps/common/[^/]*' "$out/play/play-run.txt" 2>/dev/null | cut -d/ -f3)
[[ -z $game ]] && game=$(/usr/bin/grep -a -m1 -o 'MacShack Play: [^ ]*' "$out/play/play-run.txt" 2>/dev/null | sed 's|.*/||')
game=${game:-unknown}
final="${out%-pulling}-${game//[^A-Za-z0-9._-]/_}"
mv "$out" "$final" && out=$final

# Crash reports from today, MacShack's and Play's.
xcrun devicectl device info files --device "$dev" --domain-type systemCrashLogs 2>/dev/null |
  /usr/bin/grep -o "[^ ]*MacShack[^ ]*-$(date +%Y-%m-%d)-[0-9]*\.ips" | while read f; do
  dc copy from --domain-type systemCrashLogs --source "$f" --destination "$out/crashes/${f:t}"; done

echo "$out"
du -sh "$out"/* 2>/dev/null
/usr/bin/grep -a -h -E 'Unhandled page fault|exit .* reported|exited with code' "$out/play/play-run.txt" 2>/dev/null | tail -3
