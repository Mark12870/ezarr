#!/bin/bash
# Installs the host-level (Ubuntu server) configuration kept in this repo.
# Run on the media server from inside the ezarr checkout:  ./server/install.sh
set -euo pipefail

EZARR_DIR="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
RUN_USER="${SUDO_USER:-$USER}"

echo "Installing ezarr server config (dir: $EZARR_DIR, user: $RUN_USER)"

# --- Daily container updates and config backup (systemd timers) ---
if ! dpkg -s zstd >/dev/null 2>&1; then sudo apt-get install -y zstd; fi
for unit in ezarr-update.service ezarr-update.timer ezarr-backup.service ezarr-backup.timer; do
  sed -e "s|@EZARR_DIR@|$EZARR_DIR|g" -e "s|@USER@|$RUN_USER|g" \
    "$EZARR_DIR/server/systemd/$unit" | sudo tee "/etc/systemd/system/$unit" >/dev/null
done
chmod +x "$EZARR_DIR/update_containers.sh" "$EZARR_DIR/server/backup/backup_config.sh"
sudo systemctl daemon-reload
sudo systemctl enable --now ezarr-update.timer ezarr-backup.timer
systemctl list-timers ezarr-update.timer ezarr-backup.timer --no-pager

# --- Automatic security updates (unattended-upgrades) ---
if ! dpkg -s unattended-upgrades >/dev/null 2>&1; then sudo apt-get install -y unattended-upgrades; fi
if ! sudo cmp -s "$EZARR_DIR/server/apt/20auto-upgrades" /etc/apt/apt.conf.d/20auto-upgrades; then
  sudo install -m 644 -o root -g root "$EZARR_DIR/server/apt/20auto-upgrades" /etc/apt/apt.conf.d/20auto-upgrades
  echo "Installed /etc/apt/apt.conf.d/20auto-upgrades"
fi

# --- Network: fixed WiFi name, ethernet optional, boot waits for WiFi ---
# No credentials here: the WiFi connection (SSID/password) stays in the server's own
# netplan file, under the key "wifi0" (see server/README.md).
# Not applied live (renaming the interface would drop the connection); takes effect on reboot.
NETDIR="$EZARR_DIR/server/network"
LINK_DST=/etc/systemd/network/10-ezarr-wifi.link
YAML_DST=/etc/netplan/90-ezarr.yaml
WAIT_DST=/etc/systemd/system/systemd-networkd-wait-online.service.d/50-ezarr-wifi.conf
NET_CHANGED=0

install_if_changed() {  # <src> <dst> <mode>
  if ! sudo cmp -s "$1" "$2"; then
    sudo install -D -m "$3" -o root -g root "$1" "$2"
    echo "Installed $2"
    NET_CHANGED=1
  fi
}

# Ethernet DHCP + optional: safe on its own (the boot just stops waiting for the ethernet link).
install_if_changed "$NETDIR/90-ezarr.yaml" "$YAML_DST" 600

# Ethernet + WiFi in the same LAN: each interface answers ARP only for its own address.
# Harmless with WiFi only, so it is applied right away.
ARP_DST=/etc/sysctl.d/60-ezarr-arp.conf
if ! sudo cmp -s "$NETDIR/60-ezarr-arp.conf" "$ARP_DST"; then
  sudo install -m 644 -o root -g root "$NETDIR/60-ezarr-arp.conf" "$ARP_DST"
  sudo sysctl -q -p "$ARP_DST"
  echo "Installed $ARP_DST"
fi

# The rename to wifi0 is only safe if the server's netplan already configures "wifi0",
# otherwise WiFi would have no config after reboot. Only top-level keys are read (no secrets printed).
WIFI_KEYS="$(sudo netplan get wifis 2>/dev/null | { grep -E '^[^ #][^:]*:' || true; } | cut -d: -f1 | tr '\n' ' ')"
if echo " $WIFI_KEYS " | grep -q " wifi0 "; then
  install_if_changed "$NETDIR/10-ezarr-wifi.link" "$LINK_DST" 644
  install_if_changed "$NETDIR/wait-online-wifi.conf" "$WAIT_DST" 644
  OTHER_WIFI="$(echo "$WIFI_KEYS" | tr ' ' '\n' | { grep -vE '^(wifi0)?$' || true; } | tr '\n' ' ')"
  if [ -n "$OTHER_WIFI" ]; then
    echo "!! netplan still defines other WiFi entries: $OTHER_WIFI- remove them (see server/README.md)"
  fi
else
  echo "!! netplan has no WiFi entry 'wifi0' (found: ${WIFI_KEYS:-none})."
  echo "!! Skipping the WiFi rename. Do the one-time manual step in server/README.md, then re-run this script."
  if [ -f "$LINK_DST" ]; then
    echo "!! DANGER: $LINK_DST is installed but netplan has no 'wifi0' - WiFi will NOT work after reboot!"
  fi
fi

if [ "$NET_CHANGED" = 1 ]; then
  sudo netplan generate
  sudo systemctl daemon-reload
  if [ -f "$LINK_DST" ]; then
    echo "== Name the WiFi card will get on next boot (expect wifi0): =="
    for dev in /sys/class/net/*; do
      [ -d "$dev/wireless" ] || continue
      sudo udevadm test-builtin net_setup_link "$dev" 2>&1 | grep -E "ID_NET_LINK_FILE=|ID_NET_NAME=|NAME=" || true
    done
  fi
  echo ">> Network config changed. Reboot to activate it (sudo reboot)."
else
  echo "Network config up to date"
fi

# --- Storage: media disk mounted at ROOT_DIR/data/media, disk health monitoring ---
# The media disk is an ext4 filesystem with the label "ezarr-media" (see server/README.md).
STORDIR="$EZARR_DIR/server/storage"
ROOT_DIR="$({ grep -E '^ROOT_DIR=' "$EZARR_DIR/.env" || true; } | tail -n1 | cut -d= -f2- | sed -E "s/^[\"'](.*)[\"']\$/\1/")"
[ -n "$ROOT_DIR" ] || { echo "!! ROOT_DIR missing in .env"; exit 1; }
MEDIA_DIR="$(realpath -m "$ROOT_DIR/data/media")"
MOUNT_UNIT="$(systemd-escape -p --suffix=mount "$MEDIA_DIR")"
STOR_CHANGED=0

if ! dpkg -s smartmontools >/dev/null 2>&1; then
  sudo apt-get install -y smartmontools
fi
if ! sudo cmp -s "$EZARR_DIR/server/smartd/smartd.conf" /etc/smartd.conf; then
  sudo install -m 644 -o root -g root "$EZARR_DIR/server/smartd/smartd.conf" /etc/smartd.conf
  sudo systemctl enable smartmontools.service
  sudo systemctl restart smartmontools.service
  echo "Installed /etc/smartd.conf"
fi

if sudo blkid -L ezarr-media >/dev/null 2>&1; then
  TMPS="$(mktemp -d)"
  sed "s|@MEDIA_DIR@|$MEDIA_DIR|g" "$STORDIR/media.mount" > "$TMPS/mount"
  sed "s|@MEDIA_DIR@|$MEDIA_DIR|g" "$STORDIR/docker-wait-media.conf" > "$TMPS/dropin"
  for pair in "$TMPS/mount:/etc/systemd/system/$MOUNT_UNIT" \
              "$TMPS/dropin:/etc/systemd/system/docker.service.d/50-ezarr-media.conf"; do
    src="${pair%%:*}"; dst="${pair#*:}"
    if ! sudo cmp -s "$src" "$dst"; then
      sudo install -D -m 644 -o root -g root "$src" "$dst"
      echo "Installed $dst"
      STOR_CHANGED=1
    fi
  done
  rm -rf "$TMPS"
  if [ "$STOR_CHANGED" = 1 ]; then sudo systemctl daemon-reload; fi
  sudo systemctl enable "$MOUNT_UNIT" >/dev/null 2>&1
  if ! findmnt -rn "$MEDIA_DIR" >/dev/null; then
    # Never mount over existing files: they would be hidden (and the library would look different).
    if [ -n "$(sudo find "$MEDIA_DIR" -mindepth 1 -maxdepth 1 2>/dev/null | head -n1)" ]; then
      echo "!! $MEDIA_DIR is not empty - not mounting the media disk over it."
      echo "!! Move its contents onto the disk first (see server/README.md)."
    else
      sudo mkdir -p "$MEDIA_DIR"
      sudo systemctl start "$MOUNT_UNIT"
      echo "Mounted media disk at $MEDIA_DIR"
    fi
  fi
else
  echo "No filesystem labeled 'ezarr-media' - skipping media disk mount (see server/README.md)"
fi
