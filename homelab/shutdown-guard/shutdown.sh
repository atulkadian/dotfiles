#!/bin/bash
# Makes sure that a shutdown or restart that gets stuck doesn't stay stuck.
#   bash shutdown.sh              preview: says what would change, changes nothing
#   sudo bash shutdown.sh apply   makes the changes. Restart afterwards.
#   sudo bash shutdown.sh check   reports what is working
#   sudo bash shutdown.sh undo    puts everything back
# Run recovery.sh before this one: it turns the hardware watchdog on.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mode=${1:-preview}
HOOK=/usr/lib/systemd/system-shutdown/poweroff-watchdog
LIMITS="/etc/systemd/system/poweroff.target.d/homelab.conf /etc/systemd/system/reboot.target.d/homelab.conf"
GRUB=/etc/default/grub.d/91-homelab-shutdown.cfg
GUARD=/usr/local/sbin/power-guard

case $mode in preview | apply | check | undo) ;; *) sed -n '3,6p' "$0"; exit 1 ;; esac
[ "$mode" = preview ] || [ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }

# put <path> <mode>: writes stdin there.
put() {
  if [ "$mode" = apply ]; then
    mkdir -p "$(dirname "$1")"; cat > "$1"; chmod "$2" "$1"; echo "  wrote $1"
  else
    echo "  would write $1"; sed 's/^/      | /'
  fi
}

install_all() {
  echo "1. Force it after 5 minutes if apps don't stop. The normal limit is 30 minutes"
  for f in $LIMITS; do
    put "$f" 644 <<'E'
[Unit]
JobTimeoutSec=5min
E
  done
  echo "2. Restart if the laptop doesn't switch off at the end"
  put $HOOK 755 < "$here/files/poweroff-watchdog"
  # Without this the kernel turns the watchdog off again just before the last step.
  put $GRUB 644 <<'E'
GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT watchdog.stop_on_reboot=0"
E
  echo "3. Keep the screen on during power-guard's shutdowns, so it shows where one got stuck"
  if [ "$mode" = apply ]; then
    [ -e /etc/homelab/power-guard.before-shutdown ] || install -D -m 755 $GUARD /etc/homelab/power-guard.before-shutdown
    install -m 755 "$here/files/power-guard" $GUARD; echo "  wrote $GUARD"
    systemctl daemon-reload; update-grub
  else
    echo "  would change $GUARD:"; diff $GUARD "$here/files/power-guard" | sed 's/^/      /' || true
  fi
}

undo_all() {
  # shellcheck disable=SC2086
  rm -f $HOOK $LIMITS $GRUB
  [ ! -e /etc/homelab/power-guard.before-shutdown ] || mv /etc/homelab/power-guard.before-shutdown $GUARD
  systemctl daemon-reload; update-grub
  echo "Undone. Restart to finish."
}

result() { if "${@:2}" >/dev/null 2>&1; then echo "  ok    $1"; else echo "  LOOK  $1"; bad=1; fi; }
check_all() {
  bad=0
  result "the watchdog is on" grep -qx active /sys/class/watchdog/watchdog0/state
  result "the watchdog stays on while switching off" grep -qx 0 /sys/module/watchdog/parameters/stop_on_reboot
  result "the last step turns the watchdog on" test -x $HOOK
  result "shutdowns are forced after 5 minutes" bash -c '[ "$(systemctl show -p JobTimeoutUSec --value poweroff.target)" = 5min ]'
  result "restarts are forced after 5 minutes" bash -c '[ "$(systemctl show -p JobTimeoutUSec --value reboot.target)" = 5min ]'
  result "power-guard keeps the screen on" cmp "$here/files/power-guard" $GUARD
  return $bad
}

case $mode in
  preview) echo "PREVIEW. Nothing is changed."; echo; install_all; echo; echo "To make these changes: sudo bash shutdown.sh apply" ;;
  apply) install_all; echo; echo "Done. Restart, then run: sudo bash shutdown.sh check" ;;
  check) check_all ;;
  undo) undo_all ;;
esac
