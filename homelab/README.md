# Homelab

Turns an old Intel laptop into an always-on Ubuntu server that recovers by
itself from power cuts, crashes and lost Wi-Fi.

**The recovery setup in step 7 has not been tested on the laptop yet.**

```
├── recovery/
│   ├── first-changes.sh  boot, lid, screen and time zone fixes
│   ├── recovery.sh       power, crash and Wi-Fi recovery
│   └── files/            what recovery.sh installs
└── setup.sh              Docker and more in one go; not used here, see below
```

`first-changes.sh` and `recovery.sh` change nothing unless run with `apply`,
and `undo` reverts them. Copy the whole `recovery/` folder to the server and
run them from inside it.

## Steps

1. Install Ubuntu Server 26.04.1.

2. Fix Wi-Fi. This removes the lines that tie the network settings to one
   card, which broke them during the install:

   ```bash
   sudo sed -i -E '/match:|macadd|set-name/d' /etc/netplan/*.yaml
   sudo netplan apply
   ```

3. Make the first changes. They block the nouveau graphics driver, which
   crashed at start, and keep the server running with the lid closed. Restart
   only if `apply` ends with `READY TO RESTART`:

   ```bash
   bash first-changes.sh
   sudo bash first-changes.sh apply
   sudo reboot
   sudo bash first-changes.sh check
   ```

4. Install updates and restart:

   ```bash
   sudo apt update && sudo apt full-upgrade
   sudo reboot
   ```

5. Install [Tailscale](https://tailscale.com/download/linux), run
   `sudo tailscale up`, and disable key expiry for the server in the admin
   console.

6. Install [Docker](https://docs.docker.com/engine/install/ubuntu/) and the
   [Doppler CLI](https://docs.doppler.com/docs/install-cli) from their official
   packages. Limit the container logs in `/etc/docker/daemon.json`, then run
   `sudo systemctl restart docker`:

   ```json
   {
     "log-driver": "json-file",
     "log-opts": { "max-size": "10m", "max-file": "3" }
   }
   ```

7. Set up recovery. Read the preview before applying:

   ```bash
   bash recovery.sh
   sudo bash recovery.sh apply
   sudo reboot
   sudo bash recovery.sh check
   ```

   `check` expects a drive mounted at `/mnt/storage`, which these scripts do
   not set up.

Settings live in `/etc/homelab/homelab.conf` on the server. Alert addresses go
there, not in this public repo.

## Turning it off

Recovery sets a wake-up alarm, so a normal shutdown does not last. To move or
store the laptop:

```bash
sudo power-guard stay-off
```

## setup.sh

This was not run on the laptop. It is `server/arm64/setup.sh` with Intel and
AMD allowed, and also installs Nginx and Certbot and opens ports 80 and 443.
The homelab skips those because it will use Cloudflare Tunnel, which needs no
open ports.
