# Homelab

An old laptop running Ubuntu Server around the clock. It keeps going with the
lid closed, shuts down cleanly in a long power cut, turns itself back on, and
reconnects Wi-Fi when it drops.

- [How it fits together](#how-it-fits-together)
- [Set up from scratch](#set-up-from-scratch)
- [Everyday use](#everyday-use)
- [What happens when something fails](#what-happens-when-something-fails)
- [Settings](#settings)
- [What the scripts change](#what-the-scripts-change)
- [Heat guard](#heat-guard)
- [Shutdown guard](#shutdown-guard)
- [Troubleshooting](#troubleshooting)
- [Test results](#test-results)
- [Still to do](#still-to-do)

In the commands below, `<user>` is the login name and `<server>` is the
server's name in Tailscale.

## How it fits together

| Part | Role |
| ---- | ---- |
| Laptop | An old one, with its battery as backup power |
| Storage | Multiple drives: an SSD for Ubuntu and the apps, and a hard drive at `/mnt/storage` for large files |
| Network | Wi-Fi |
| System | Ubuntu Server LTS |

Tailscale gives private access from anywhere. Cloudflare Tunnel is planned for
public sites. Neither needs an open port on the router.

```
homelab/
├── heat-guard/
│   ├── heat.sh           slows the processor down when it gets hot
│   └── files/            what heat.sh installs
├── recovery/
│   ├── first-changes.sh  graphics, lid, screen, time zone and start menu
│   ├── recovery.sh       power, crash and Wi-Fi recovery
│   └── files/            what recovery.sh installs, and the default settings
├── shutdown-guard/
│   ├── shutdown.sh       stops a stuck shutdown staying stuck
│   └── files/            what shutdown.sh installs
└── setup.sh              not used on this laptop, see the end
```

## Set up from scratch

Stay at the laptop with the charger in until step 7 is finished.

### 1. Install Ubuntu Server

Download [Ubuntu Server](https://ubuntu.com/download/server), check it against
the published checksum and write it to a USB stick. In Rufus, choose GPT and
UEFI. Start the laptop, tap **Esc** for the boot menu and pick the UEFI entry
for the stick.

**The installer can erase every drive.** If the hard drive already holds files
you want, do not reformat it. Give its existing partition the mount point
`/mnt/storage` and leave its format unchanged.

| Screen | Choose |
| ------ | ------ |
| Network | Your Wi-Fi. If it never gets an address, use the fix in step 2 |
| Storage | The whole SSD, without LVM |
| Hard drive | On a first install: reformat, then one ext4 partition mounted at `/mnt/storage` |
| SSH | Install OpenSSH server, and import your keys from GitHub |
| Snaps | None |

### 2. Fix Wi-Fi

The installer writes `match:` lines that Ubuntu Server does not accept for
Wi-Fi, so it never connects. Remove them:

```bash
sudo sed -i -E '/match:|macadd|set-name/d' /etc/netplan/*.yaml
sudo netplan apply
ip -br a
```

The Wi-Fi card should show an address within about 20 seconds. During the
install, press **Ctrl+Alt+F2** for a shell and **Ctrl+Alt+F1** to go back.

The installed system needs the same fix at its first start. It waits about two
minutes for the network before it shows a login prompt.

### 3. Make the first changes

Get this repo onto the server:

```bash
git clone https://github.com/atulkadian/dotfiles.git
cd dotfiles/homelab/recovery
```

Preview, then apply:

```bash
bash first-changes.sh
sudo bash first-changes.sh apply
```

Restart only if it ends with `READY TO RESTART`. Then check it:

```bash
sudo reboot
```

```bash
cd dotfiles/homelab/recovery
sudo bash first-changes.sh check
```

### 4. Install updates

Follow [Update and restart](#update-and-restart).

### 5. Install Tailscale

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
```

Open the link it prints and sign in. In the
[admin console](https://login.tailscale.com/admin/machines), choose **Disable
key expiry** for the server, or it will drop off Tailscale one day. Then test
from another network, such as a phone hotspot:

```bash
ssh <user>@<server>
```

### 6. Install Docker and Doppler

Install [Docker](https://docs.docker.com/engine/install/ubuntu/) and the
[Doppler CLI](https://docs.doppler.com/docs/install-cli) from their official
packages. Limit the container logs, which otherwise grow until the SSD is full.
This replaces any existing `daemon.json`:

```bash
echo '{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" } }' |
  sudo tee /etc/docker/daemon.json
sudo systemctl restart docker
sudo usermod -aG docker "$USER"
```

Log out and back in, then test it:

```bash
docker run --rm hello-world
```

Nginx, Certbot and open ports are not needed, because public sites will go
through Cloudflare Tunnel.

### 7. Set up recovery

From `dotfiles/homelab/recovery`, preview, then apply and restart:

```bash
bash recovery.sh
sudo bash recovery.sh apply
sudo reboot
```

After the restart, from the same folder:

```bash
sudo bash recovery.sh check
```

Every line should say `ok`. A note about a missing alert address is expected
until you [set one](#settings).

Then install the [shutdown guard](#shutdown-guard), which needs the watchdog
that `recovery.sh` turns on.

### 8. Check the hard drive

```bash
sudo apt install --no-install-recommends smartmontools
lsblk -o NAME,SIZE,MODEL,MOUNTPOINT
```

Find the drive mounted at `/mnt/storage` and use its name in place of `sdX`:

```bash
sudo smartctl -H -A /dev/sdX
sudo smartctl -t short /dev/sdX
```

Three minutes later, this should say `Completed without error`:

```bash
sudo smartctl -l selftest /dev/sdX
```

## Everyday use

| To | Run |
| -- | --- |
| Connect | `ssh <user>@<server>` |
| Check everything | `sudo bash recovery.sh check` in `homelab/recovery` |
| See charger, battery and next wake-up | `sudo power-guard status` |
| See what the guards did | `sudo journalctl -t power-guard -t net-guard` |
| Restart | `sudo reboot`, then allow about 3 minutes |
| Turn off and stay off | `sudo power-guard stay-off` |
| See failed services | `systemctl --failed` |
| See disk space | `df -h / /mnt/storage` |

**A normal shutdown does not last.** The laptop always has a wake-up set within
the next hour. Use `stay-off` to move or store it. Everything resumes the next
time you turn it on.

### Update and restart

Security updates install every day, but the server never restarts for them.
About once a week, see whether it needs to:

```bash
[ -f /var/run/reboot-required ] && echo "Restart needed" || echo "No restart needed"
```

To install all updates, use tmux. Some updates restart the network, which can
freeze an SSH window while the update carries on:

```bash
tmux new -s updates
```

```bash
sudo apt update && sudo apt upgrade
```

If the window freezes, connect again and run `tmux attach -t updates`.

Before restarting, check the Wi-Fi settings and start files:

```bash
sudo netplan generate &&
  sudo grub-script-check /boot/grub/grub.cfg &&
  sudo grep -q 'module_blacklist=nouveau' /boot/grub/grub.cfg &&
  sudo lsinitrd /boot/initrd.img >/dev/null &&
  echo READY
```

If it does not print `READY`, do not restart until you know why.

## What happens when something fails

| Problem | What the server does | What you do |
| ------- | -------------------- | ----------- |
| Short power cut | Runs on battery | Nothing |
| Long power cut | Shuts down at 50% and wakes later to check for power | Nothing, or press the power button to start it sooner |
| Kernel crash | Restarts after 30 seconds | Nothing |
| Freeze | The hardware watchdog restarts it after about a minute | Nothing |
| Apps don't stop during a shutdown or restart | Forces it after 5 minutes | Nothing |
| Shutdown gets stuck at the very end | The watchdog restarts it after about 2 minutes | Shut it down again if you wanted it off |
| Wi-Fi drops or the router is off | Reconnects after 6 minutes, then every 10. Restarts once after an hour | Check the router |
| Internet provider is down | Nothing, as long as the router answers | Wait |
| New router, Wi-Fi name or password | Cannot connect | Update `/etc/netplan` at the laptop |
| Hard drive fails | May stop during startup, before Wi-Fi and Tailscale | See [Troubleshooting](#it-stops-during-startup-because-of-the-hard-drive) |

Some of these are not tested yet. See [Test results](#test-results).

### Long power cuts

1. The server shuts down after three checks in a row, one minute apart, find it
   on battery at 50% or less.
2. It wakes 30 minutes later. If power is back, it stays on. If not, it shuts
   down again a few minutes later.
3. The next waits are 1, 2 and 4 hours, then 4 hours each time. At 20% battery or
   less, it waits 12 hours.
4. The waits start from 30 minutes again once it has been up for 10 minutes and
   has mains power.

The laptop does not notice power returning while it is off, so it can stay off
until its next wake-up. The power button starts it straight away.

If the battery dies before a clean shutdown, a wake-up is already set for
within the hour. If power is still out then, someone has to press the button.

### Lost Wi-Fi

The server checks every 2 minutes whether it can reach the router. The one
restart needs an hour offline on mains power, and it never happens on battery.
After it, the server only reconnects until it has reached the router again, so
a router that stays off does not cause repeated restarts.

## Settings

Edit `/etc/homelab/homelab.conf` on the server. Changes apply within two
minutes, and running `recovery.sh apply` again keeps them. After that, run
`shutdown.sh apply` again too. See [Shutdown guard](#shutdown-guard).

| Setting | Default | Meaning |
| ------- | ------- | ------- |
| `CHARGE_LIMIT` | `80` | Stop charging at this percentage |
| `LOW_BATTERY` | `50` | Shut down at or below this, on battery |
| `EMPTY_BATTERY` | `20` | At or below this, wait 12 hours between wake-ups |
| `WAKE_MINUTES` | `"30 60 120 240"` | Wait before each wake-up in one outage. The last one repeats |
| `SAFETY_WAKE` | `60` | While running, keep a wake-up set this many minutes ahead |
| `WIFI_RESTART` | `yes` | Restart once after an hour without the router. `no` turns it off |
| `ALIVE_URL` | empty | Called every 2 minutes while online. Reports a failure if the hard drive is not mounted |
| `POWER_URL` | empty | Called every 2 minutes while online and on mains power |

The last two are for [healthchecks.io](https://healthchecks.io), which alerts
you when the calls stop. Keep those addresses on the server. This repo is
public.

## What the scripts change

Both scripts in `recovery` take the same commands. Preview is the default and
changes nothing.

| Command | Does |
| ------- | ---- |
| `bash <script>` | shows what would change |
| `sudo bash <script> apply` | makes the changes, without restarting |
| `sudo bash <script> check` | reports what works |
| `sudo bash <script> undo` | removes the changes. Restart to finish |

**`first-changes.sh`** makes the laptop safe to restart:

- blocks the nouveau graphics driver, which crashed at start
- keeps the server running with the lid closed
- turns the screen off after a minute without typing
- shows the start menu for 5 seconds, as a way back in
- sets the time zone
- stops cloud-init from rewriting the Wi-Fi settings

**`recovery.sh`** makes it look after itself. It refuses to apply while nouveau
is loaded, because the driver's crash could cause a restart loop. It:

- turns off sleep, and ignores a short press of the power button while running
- installs `power-guard`, which runs every minute for the charge limit,
  shutdown and wake-ups
- installs `net-guard`, which runs every 2 minutes for Wi-Fi and alerts
- turns on the hardware watchdog and restarts after kernel crashes
- skips the wait at the start menu after a failed start, and repairs disks
  automatically
- turns off Wi-Fi power saving
- installs security updates daily, without automatic restarts

## Heat guard

`heat-guard` slows the processor down before the laptop gets hot enough to
switch itself off. It checks the temperature every 2 seconds:

| Temperature | What it does |
| ----------- | ------------ |
| 80°C or more | Slows down a step at each check |
| 90°C or more | Goes straight to the slowest speed, 25% |
| 70°C or less | Speeds up again bit by bit |

Run these from `homelab/heat-guard`. No restart is needed.

| Command | Does |
| ------- | ---- |
| `bash heat.sh` | shows what would change |
| `sudo bash heat.sh apply` | installs and starts it |
| `sudo bash heat.sh check` | reports what works, the temperature and the speed limit |
| `sudo bash heat.sh test` | loads the processor for 5 minutes, and stops early at 93°C |
| `sudo bash heat.sh undo` | removes it and returns to full speed |

To change a setting, add it to `/etc/homelab/homelab.conf`:

| Setting | Default | Meaning |
| ------- | ------- | ------- |
| `SLOW_AT` | `80` | Start slowing down at this temperature, in °C |
| `HOT_AT` | `90` | Go to the slowest speed at this temperature |
| `COOL_AT` | `70` | Speed up again at or below this temperature |
| `MIN_SPEED` | `25` | Slowest speed, as a percentage of full speed |
| `MAX_SPEED` | `100` | Fastest speed. Lower it to keep the processor cooler all the time |

Then restart it:

```bash
sudo systemctl restart heat-guard
```

## Shutdown guard

A shutdown once got stuck after the disks were finished, with the power still
on. The cause is not known. `shutdown.sh` does not fix it, but stops a stuck
shutdown staying stuck:

- If the laptop does not switch off at the very end, the hardware watchdog
  restarts it after about 2 minutes. systemd itself uses the watchdog for
  restarts, not for switching off.
- Apps get 5 minutes to stop, then the shutdown or restart is forced. The
  normal limit is 30 minutes.
- The screen stays on during `power-guard` shutdowns, to show where one got
  stuck.

Run `recovery.sh` first, because it turns on the watchdog. Then run these from
`homelab/shutdown-guard`:

| Command | Does |
| ------- | ---- |
| `bash shutdown.sh` | shows what would change |
| `sudo bash shutdown.sh apply` | makes the changes. Restart afterwards |
| `sudo bash shutdown.sh check` | reports what works |
| `sudo bash shutdown.sh undo` | puts everything back. Restart to finish |

It replaces the `power-guard` from the `recovery` folder. Running
`recovery.sh apply` again puts the old one back, so run `shutdown.sh apply`
again after that.

It does not catch a freeze just before the disks are closed.

## Troubleshooting

### I can't connect

1. After a restart, wait 3 minutes. The server can be up for about two minutes
   before other devices reach it.
2. Try its home network address from the same Wi-Fi. If that works, the problem
   is Tailscale: run `tailscale status` on the server.
3. Check that the router is on and the laptop has power.
4. At the laptop, log in and run `ip -br a`. If Wi-Fi has no address, run
   `sudo netplan apply`. If that reports an error about `match`, repeat the
   [Wi-Fi fix](#2-fix-wi-fi).

### It doesn't start

Turn it on and use the 5 second start menu:

- **It hangs or the screen stays blank:** the graphics block may be the cause.
  Press **e**, delete `module_blacklist=nouveau` from the line that begins with
  `linux`, then press **Ctrl+X**. This lasts for one start.
- **It broke after an update:** choose **Advanced options** and an older
  kernel. Ubuntu may have removed it. `ls /boot/vmlinuz-*` lists what is there.

### It stops during startup because of the hard drive

`recovery.sh` deliberately leaves `/etc/fstab` alone, so Ubuntu treats
`/mnt/storage` as required. This way in has not been tested:

1. In the start menu, press **e**, add `fstab=no` to the end of the line that
   begins with `linux`, and press **Ctrl+X**.
2. Log in and make the SSD writable: `sudo mount -o remount,rw /`
3. Run `sudo nano /etc/fstab` and put `#` before the `/mnt/storage` line.
4. Run `sudo reboot`.

Do not start Immich until the drive is back, or its files could land on the
SSD.

### It froze

Give the watchdog a few minutes. If it froze while shutting down, take a photo
of the screen first. Otherwise hold the power button for 10 seconds, then press
it once.

### It shut down by itself

Look at the end of the previous run:

```bash
sudo journalctl -b -1 -t power-guard -t net-guard
```

### The battery stays below 100%

That is the 80% limit, which slows wear. A battery already above 80% stays
where it is until it is used.

## Test results

Tested on the laptop before any apps were running.

| Test | Result |
| ---- | ------ |
| `recovery.sh check` after a restart | Every line `ok`, no alert address set |
| Restart | Back on Wi-Fi without a login |
| Lid closed | Stays on and online, screen off |
| Wake from off, charger in | Turned itself on after 2 minutes |
| About 50 minutes on battery | No restarts or dropped connections |
| Charge limit | Stops at 80%, resumes below it |
| Hard drive | SMART passed, short self-test completed without error |

How long the battery lasts with the apps running is not measured yet.

To repeat the wake test, stay at the laptop with the charger in:

```bash
sudo systemctl stop power-guard.timer; sudo rtcwake -m off -s 120
```

## Still to do

- [ ] Router off for 10 minutes
- [ ] Long power cut, with shutdown and wake-up
- [ ] Battery life and temperature with the apps running
- [ ] Alerts when the server goes quiet
- [ ] A second copy of the files on the hard drive
- [ ] Apps and Cloudflare Tunnel

The crash restart, freeze restart and one-hour Wi-Fi restart are set up but
have not been triggered on the laptop. The stuck shutdown was tested in a
virtual machine, not reproduced on the laptop.

**Router test.** Switch the router off for 10 minutes, then on. Within about 10
minutes the server should be reachable, and its log should show it reconnecting:

```bash
uptime
sudo journalctl -b -t net-guard
```

**Power cut test.** Raise the shutdown level and shorten the wait:

```bash
sudo sed -i -E 's/^LOW_BATTERY=[0-9]+/LOW_BATTERY=75/; s/^WAKE_MINUTES="[^"]*"/WAKE_MINUTES="10"/' /etc/homelab/homelab.conf
```

Unplug the charger and wait for the laptop to shut down, just after the battery
reaches 75%. Plug it back in. It should start by itself within 10 minutes of
shutting down. Then put the settings back:

```bash
sudo sed -i -E 's/^LOW_BATTERY=[0-9]+/LOW_BATTERY=50/; s/^WAKE_MINUTES="[^"]*"/WAKE_MINUTES="30 60 120 240"/' /etc/homelab/homelab.conf
```

## Apps

None are deployed yet. They will run in Docker on the SSD, with only Immich's
files on the hard drive.

## About setup.sh

`setup.sh` was not run on this laptop. It is
[`server/arm64/setup.sh`](../server/arm64/setup.sh) with Intel and AMD allowed,
for a cloud server that uses Nginx. It installs Docker, Nginx, Certbot and
Doppler, and opens ports 80 and 443.
