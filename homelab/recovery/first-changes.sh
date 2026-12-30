#!/bin/bash
# The first changes to the server. Small on purpose, and followed by one restart.
#   bash first-changes.sh              preview: says what would change, changes nothing
#   sudo bash first-changes.sh apply   makes the changes, then checks them. Does not restart.
#   sudo bash first-changes.sh check   checks again, before or after the restart
#   sudo bash first-changes.sh undo    puts everything back
set -euo pipefail
mode=${1:-preview}
ZONE=Asia/Kolkata
BLOCK=/etc/modprobe.d/homelab-nouveau.conf
GRUB=/etc/default/grub.d/80-homelab-first.cfg
LID=/etc/systemd/logind.conf.d/lid.conf
CLOUD=/etc/cloud/cloud.cfg.d/99-homelab-network.cfg
OLD_ZONE=/etc/homelab/old-timezone
CFG=/boot/grub/grub.cfg

case $mode in preview | apply | check | undo) ;; *) sed -n '3,6p' "$0"; exit 1 ;; esac
[ "$mode" = preview ] || [ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }

put() {
  if [ "$mode" = apply ]; then
    mkdir -p "$(dirname "$1")"; cat > "$1"; chmod 644 "$1"; echo "  wrote $1"
  else
    echo "  would write $1"; sed 's/^/      | /'
  fi
}
zone() { timedatectl show -p Timezone --value; }

changes() {
  echo "1. Block the nouveau graphics driver, which crashed at start"
  # The kernel itself refuses the module, from its first moment, whatever is in
  # the early boot image. So that image does not need rebuilding for this.
  # GRUB_CMDLINE_LINUX also covers the recovery entries of the menu.
  put $GRUB <<'X'
GRUB_CMDLINE_LINUX="$GRUB_CMDLINE_LINUX module_blacklist=nouveau"
GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT consoleblank=60"
GRUB_TIMEOUT_STYLE=menu
GRUB_TIMEOUT=5
X
  put $BLOCK <<'X'
blacklist nouveau
X
  echo "2. Screen off after a minute without typing, and a 5 second start menu as a way back in"
  echo "  both are in the first file above"
  echo "3. Keep running with the lid closed"
  put $LID <<'X'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
X
  echo "4. Time zone: $(zone) to $ZONE"
  echo "5. Keep the Wi-Fi settings as they are: stop cloud-init rewriting them at start"
  put $CLOUD <<'X'
network: {config: disabled}
X
  echo "6. Rebuild the start menu with update-grub"
  if [ "$mode" = apply ]; then
    mkdir -p /etc/homelab
    [ -e $OLD_ZONE ] || zone > $OLD_ZONE
    timedatectl set-timezone $ZONE
    [ -e $CFG.before-homelab ] || cp -p $CFG $CFG.before-homelab
    update-grub
  fi
}

ok() { echo "  ok    $1"; }
bad() { echo "  STOP  $1"; failed=1; }
t() { if "${@:2}" >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; }

# Every kernel line of the start menu, recovery entries included.
kernels() { grep -E '^\s*linux(efi)?\s+\S*vmlinuz' $CFG; }
every_kernel_has() { [ -n "$(kernels)" ] && ! kernels | grep -qv -- "$1"; }
running_kernel_listed() { kernels | grep -q "vmlinuz-$(uname -r) "; }
images_exist() {
  local f files
  files=$(grep -oE '(vmlinuz|initrd\.img)-[^ ]+' $CFG | sort -u)
  [ -n "$files" ] || return 1
  for f in $files; do [ -s "/boot/$f" ] || return 1; done
}
# Valid, with a Wi-Fi network in it, and without the match lines that broke the installer.
wifi_ok() { local n; n=$(netplan get) && grep -q 'access-points:' <<<"$n" && ! grep -q 'match:' <<<"$n"; }
is_a_module() { local f; f=$(modinfo -n nouveau) && [ "$f" != "(builtin)" ]; }

check() {
  failed=0
  if grep -q 'module_blacklist=nouveau' /proc/cmdline; then
    echo "After the restart:"
    t "nouveau is not loaded" bash -c '! grep -q "^nouveau " /proc/modules'
    t "no kernel crash since the start" bash -c '! journalctl -kb | grep -qE "Oops|BUG:"'
    t "screen turns off after a minute" grep -qx 60 /sys/module/kernel/parameters/consoleblank
    t "the network is up" ping -c 2 -W 3 1.1.1.1
  else
    echo "Before the restart:"
    t "nouveau is a module, so blocking works" is_a_module
    t "every start menu entry blocks nouveau" every_kernel_has 'module_blacklist=nouveau'
    t "the running kernel is in the start menu" running_kernel_listed
    t "every kernel and boot image it names exists" images_exist
    t "every entry still names the system disk" every_kernel_has 'root='
    t "the start menu file has no errors" grub-script-check $CFG
    t "the start menu shows for 5 seconds" grep -q 'set timeout=5' $CFG
  fi
  t "cloud-init leaves the network alone" grep -q 'config: disabled' $CLOUD
  t "the Wi-Fi settings are valid" wifi_ok
  t "lid is ignored" grep -q '^HandleLidSwitch=ignore' $LID
  t "time zone is $ZONE" [ "$(zone)" = $ZONE ]
  echo
  if [ $failed = 1 ] && grep -q 'module_blacklist=nouveau' /proc/cmdline; then echo "Something above needs a look before the next step."; return 1; fi
  if [ $failed = 1 ]; then echo "DO NOT RESTART. Something above needs a look. To put it all back: sudo bash $0 undo"; return 1; fi
  if ! grep -q 'module_blacklist=nouveau' /proc/cmdline; then
    echo "READY TO RESTART. Be at the laptop, then: sudo reboot"
    echo "If it does not start: turn it on, press e in the start menu, delete"
    echo "module_blacklist=nouveau from the line that begins with linux, then press Ctrl+X."
  fi
}

undo() {
  rm -f $BLOCK $GRUB $LID $CLOUD
  if [ -e $OLD_ZONE ]; then timedatectl set-timezone "$(cat $OLD_ZONE)" || true; rm -f $OLD_ZONE; fi
  update-grub
  echo "Undone. It takes effect at the next restart, and nouveau loads again then."
}

case $mode in
  preview) echo "PREVIEW. Nothing is changed."; changes; echo; echo "To make these changes: sudo bash $0 apply" ;;
  apply) changes; echo; check ;;
  check) check ;;
  undo) undo ;;
esac
