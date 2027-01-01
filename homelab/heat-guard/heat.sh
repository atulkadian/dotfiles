#!/bin/bash
# Slows the processor down before the server gets hot enough to switch itself off.
#   bash heat.sh              preview: says what would change, changes nothing
#   sudo bash heat.sh apply   makes the changes, no restart needed
#   sudo bash heat.sh check   reports what is working
#   sudo bash heat.sh test    5 minutes of full load, stopped early if it gets too hot
#   sudo bash heat.sh undo    puts everything back
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mode=${1:-preview}
BIN=/usr/local/sbin/heat-guard
UNIT=/etc/systemd/system/heat-guard.service
LIMIT=/sys/devices/system/cpu/intel_pstate/max_perf_pct
STOP_AT=93   # the test gives up here
pids=()    # the test's load, stopped again however the test ends

case $mode in preview | apply | check | test | undo) ;; *) sed -n '2,7p' "$0"; exit 1 ;; esac
[ "$mode" = preview ] || [ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }

supported() {
  [ -e "$LIMIT" ] || { echo "This processor has no speed limit at $LIMIT, so this can't work here."; return 1; }
  grep -qx x86_pkg_temp /sys/class/thermal/thermal_zone*/type || { echo "The processor's temperature sensor is missing, so this can't work here."; return 1; }
}

show() {
  local state="would write"
  [ -e "$2" ] && { cmp -s "$1" "$2" && state="same" || state="would replace"; }
  echo "  $state: $2"
}

temp() {
  local z
  for z in /sys/class/thermal/thermal_zone*; do
    [ "$(cat "$z/type")" != x86_pkg_temp ] || { echo $(($(cat "$z/temp") / 1000)); return; }
  done
}

result() { if "${@:2}" >/dev/null 2>&1; then echo "  ok    $1"; else echo "  LOOK  $1"; bad=1; fi; }
check_all() {
  bad=0
  result "heat guard is running" systemctl is-active heat-guard
  result "heat guard starts by itself" systemctl is-enabled heat-guard
  result "processor speed can be limited" supported
  $BIN status || bad=1
  echo; echo "Last messages:"; journalctl -u heat-guard -n 5 --no-pager -o short | sed 's/^/  /'
  return $bad
}

load_test() {
  local t top=0 i
  systemctl is-active -q heat-guard || { echo "The heat guard isn't running, so I won't load the server. Run apply first."; exit 1; }
  t=$(temp)
  [ "$t" -lt 70 ] || { echo "It is already $t°C. Let it cool below 70°C first."; exit 1; }
  trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
  trap 'exit 1' INT TERM HUP
  for ((i = 0; i < 4; i++)); do timeout 310 yes > /dev/null & pids+=($!); done
  echo "Loading 4 cores for 5 minutes. Ctrl+C stops it."
  for ((i = 1; i <= 300; i++)); do
    sleep 1
    t=$(temp); ((t > top)) && top=$t
    ((i % 10)) || echo "  $((i / 60))m$((i % 60))s   $t°C   speed limit $(cat $LIMIT)%"
    # The first seconds can spike before the guard has reacted.
    if ((i > 15 && t >= STOP_AT)); then
      echo "STOPPED: $t°C even when slowed down. Clean the cooling before relying on this server."; exit 1
    fi
  done
  echo "Finished. Hottest: $top°C. Slowing down worked if the last readings stayed below 90°C."
}

case $mode in
  preview)
    echo "PREVIEW. Nothing is changed."; echo
    supported || true
    show "$here/files/heat-guard" $BIN
    show "$here/files/heat-guard.service" $UNIT
    echo "  would run: systemctl enable --now heat-guard"
    echo; echo "To make these changes: sudo bash heat.sh apply" ;;
  apply)
    supported
    install -m 755 "$here/files/heat-guard" $BIN
    install -m 644 "$here/files/heat-guard.service" $UNIT
    systemctl daemon-reload
    systemctl enable heat-guard
    systemctl restart heat-guard
    echo "Done. Now run: sudo bash heat.sh check" ;;
  check) check_all ;;
  test) load_test ;;
  undo)
    systemctl disable --now heat-guard || true
    rm -f $BIN $UNIT
    systemctl daemon-reload
    [ ! -e $LIMIT ] || echo 100 > $LIMIT
    echo "Undone. The processor runs at full speed again." ;;
esac
