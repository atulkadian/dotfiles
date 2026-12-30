#!/bin/bash
# Makes the laptop recover on its own from power cuts, crashes and lost Wi-Fi.
#   bash recovery.sh              preview: says what would change, changes nothing
#   sudo bash recovery.sh apply   makes the changes
#   sudo bash recovery.sh check   reports what is working
#   sudo bash recovery.sh undo    puts everything back
# Run first-changes.sh and restart before this one.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mode=${1:-preview}
ROOT=${ROOT:-}   # only for testing against a copy of /etc
MOUNT=/mnt/storage

case $mode in preview | apply | check | undo) ;; *) sed -n '2,6p' "$0"; exit 1 ;; esac
[ "$mode" = preview ] || [ -n "$ROOT" ] || [ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }

say() { echo "  $*"; }
# Runs a command on apply, only names it on preview.
run() { if [ "$mode" = apply ] && [ -z "$ROOT" ]; then "$@"; else say "would run: $*"; fi; }

# put <path> <mode>: writes stdin there, if it differs.
put() {
  local new; new=$(cat)
  if [ -e "$ROOT$1" ] && [ "$(cat "$ROOT$1")" = "$new" ]; then say "same: $1"; return; fi
  if [ "$mode" = apply ]; then
    mkdir -p "$(dirname "$ROOT$1")"
    printf '%s\n' "$new" > "$ROOT$1"; chmod "$2" "$ROOT$1"; say "wrote: $1"
  else
    say "would write: $1"; printf '%s\n' "$new" | sed 's/^/      | /' | head -"${3:-12}"
  fi
}

nouveau_active() { grep -q '^nouveau ' /proc/modules; }

install_all() {
  if nouveau_active; then
    echo "The nouveau graphics driver is still loaded. It crashed at start, and the kernel"
    echo "restarts on a crash, so that could loop. Run first-changes.sh and restart first."
    [ "$mode" = preview ] || exit 1
    echo
  fi

  echo "1. Never sleep, and ignore a short press of the power button"
  put /etc/systemd/logind.conf.d/power-keys.conf 644 <<'X'
[Login]
HandlePowerKey=ignore
HandleSuspendKey=ignore
HandleHibernateKey=ignore
X
  run systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target

  echo "2. Battery limit, clean shutdown on long power cuts, wake-up afterwards"
  if [ -e "$ROOT/etc/homelab/homelab.conf" ]; then say "keeping your settings: /etc/homelab/homelab.conf"
  else put /etc/homelab/homelab.conf 600 20 < "$here/files/homelab.conf"; fi
  for f in power-guard net-guard; do put /usr/local/sbin/$f 755 3 < "$here/files/$f"; done
  for f in power-guard.service power-guard.timer net-guard.service net-guard.timer; do
    put /etc/systemd/system/$f 644 3 < "$here/files/$f"
  done

  echo "3. Restart after a crash or a freeze"
  put /etc/systemd/system/watchdog-module.service 644 3 < "$here/files/watchdog-module.service"
  put /etc/systemd/system.conf.d/watchdog.conf 644 <<'X'
[Manager]
RuntimeWatchdogSec=60s
RebootWatchdogSec=5min
X
  put /etc/sysctl.d/90-panic.conf 644 <<'X'
# Restart 30 seconds after a kernel crash.
kernel.panic = 30
X
  # kdump sets this too, once it has started. This covers the time before that.
  put /etc/sysctl.d/91-panic-on-oops.conf 644 <<'X'
kernel.panic_on_oops = 1
X

  echo "4. Start without waiting for a keypress, and repair the disk by itself"
  put /etc/default/grub.d/90-homelab.cfg 644 <<'X'
GRUB_RECORDFAIL_TIMEOUT=5
GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT fsck.repair=yes"
X
  run update-grub

  echo "5. Keep Wi-Fi awake"
  put /etc/modprobe.d/homelab-wifi.conf 644 <<'X'
options iwlwifi power_save=0
options iwlmvm power_scheme=1
X

  echo "6. Security updates every day. You restart the server yourself"
  put /etc/apt/apt.conf.d/52homelab-updates 644 <<'X'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::Automatic-Reboot "false";
X

  echo "7. Turn it on"
  run systemctl daemon-reload
  run systemctl enable --now power-guard.timer net-guard.timer
  # power-guard sets the charge limit from here on, so the stand-in from the first day goes.
  if [ -e "$ROOT/etc/systemd/system/charge-limit.service" ]; then
    run systemctl disable charge-limit.service
    if [ "$mode" = apply ]; then mv "$ROOT/etc/systemd/system/charge-limit.service" "$ROOT/etc/homelab/"; say "set aside: charge-limit.service, power-guard does this now"
    else say "would set aside: charge-limit.service, power-guard does this now"; fi
  fi
  run systemctl enable watchdog-module.service
  if systemctl cat docker.service >/dev/null 2>&1; then run systemctl enable docker.service
  else say "Docker is not installed yet. It turns itself on at start when you install it."; fi
}

undo_all() {
  systemctl disable --now power-guard.timer net-guard.timer watchdog-module.service || true
  rtcwake -m disable || true
  systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target
  rm -f /etc/systemd/logind.conf.d/power-keys.conf /usr/local/sbin/{power,net}-guard \
    /etc/systemd/system/{power-guard,net-guard}.{service,timer} /etc/systemd/system/watchdog-module.service \
    /etc/systemd/system.conf.d/watchdog.conf /etc/sysctl.d/9{0-panic,1-panic-on-oops}.conf \
    /etc/default/grub.d/90-homelab.cfg \
    /etc/modprobe.d/homelab-wifi.conf /etc/apt/apt.conf.d/52homelab-updates
  rm -f /var/lib/homelab/{wifi-restarted,tries}
  systemctl daemon-reload; update-grub
  # The 80% limit from the first day comes back.
  if [ -e /etc/homelab/charge-limit.service ]; then
    mv /etc/homelab/charge-limit.service /etc/systemd/system/
    systemctl daemon-reload; systemctl enable charge-limit.service
  fi
  echo "Undone. Restart to finish. The lid and screen settings belong to first-changes.sh."
}

result() { if "${@:2}" >/dev/null 2>&1; then echo "  ok    $1"; else echo "  LOOK  $1"; bad=1; fi; }
check_all() {
  bad=0
  result "sleep is off" bash -c '[ "$(systemctl is-enabled suspend.target)" = masked ]'
  result "lid is ignored" grep -q '^HandleLidSwitch=ignore' /etc/systemd/logind.conf.d/lid.conf
  result "screen turns off after a minute" grep -qx 60 /sys/module/kernel/parameters/consoleblank
  result "nouveau is not loaded" bash -c '! grep -q "^nouveau " /proc/modules'
  result "no kernel errors since start" bash -c '! journalctl -kb | grep -qE "Oops|BUG:"'
  result "watchdog is running" bash -c 'journalctl -b _PID=1 | grep -qi "watchdog running with"'
  result "restarts after a crash" bash -c '[ "$(sysctl -n kernel.panic)" -gt 0 ] && [ "$(sysctl -n kernel.panic_on_oops)" = 1 ]'
  result "hard drive is mounted" mountpoint -q $MOUNT
  result "power check runs" systemctl is-active power-guard.timer
  result "network check runs" systemctl is-active net-guard.timer
  result "time zone is Asia/Kolkata" [ "$(timedatectl show -p Timezone --value)" = Asia/Kolkata ]
  result "Docker starts by itself" systemctl is-enabled docker
  result "SSH starts by itself" bash -c 'systemctl is-enabled ssh.socket || systemctl is-enabled ssh.service'
  result "Tailscale starts by itself" systemctl is-enabled tailscaled
  result "restarts after updates are off" bash -c 'apt-config dump Unattended-Upgrade::Automatic-Reboot | grep -q "\"false\""'
  grep -qE '^ALIVE_URL="?http' /etc/homelab/homelab.conf 2>/dev/null || echo "  note  no alert address is set in /etc/homelab/homelab.conf, so it sends no alerts"
  [ ! -e /run/reboot-required ] || echo "  note  an update is waiting for a restart: sudo reboot"
  result "nothing has failed" bash -c '[ -z "$(systemctl --failed --no-legend)" ]'
  echo; /usr/local/sbin/power-guard status || true
  return $bad
}

case $mode in
  preview) echo "PREVIEW. Nothing is changed."; echo; install_all; echo; echo "To make these changes: sudo bash recovery.sh apply" ;;
  apply) install_all; echo; echo "Done. Restart, then run: sudo bash recovery.sh check" ;;
  check) check_all ;;
  undo) undo_all ;;
esac
