#! /bin/bash
set -u

REPO_DIR=/srv/docker/pihole
WIRED="Wired connection 1"
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

sudo systemctl stop pihole-docker-compose
sudo systemctl disable pihole-docker-compose
sudo systemctl status pihole-docker-compose --no-pager

sudo systemctl stop rfkill
sudo systemctl disable rfkill
sudo systemctl status rfkill --no-pager
echo "Turning Wi-Fi and Bluetooth back on"
sudo rfkill unblock wifi
sudo rfkill unblock bluetooth

if nmcli -t -f NAME connection show | grep -qx "$WIRED"; then
    echo "Putting DNS back to the servers DHCP provides"
    sudo nmcli connection modify "$WIRED" ipv4.dns "" ipv4.ignore-auto-dns no
    WIRED_DEVICE=$(nmcli -g GENERAL.DEVICES connection show "$WIRED")
    [ -n "$WIRED_DEVICE" ] && sudo nmcli device reapply "$WIRED_DEVICE"
fi

sudo rm -f /etc/systemd/system/pihole-docker-compose.service
sudo rm -f /etc/systemd/system/rfkill.service
sudo rm -f /usr/local/bin/piholerfkillall.sh
sudo systemctl daemon-reload

# The repo directory also holds Pi-hole's settings, lists and query history (etc-pihole).
answer=n
if [ -r /dev/tty ]; then
    read -r -p "Delete Pi-hole's data in $REPO_DIR as well? [y/N] " answer < /dev/tty || answer=n
fi
if [[ "$answer" =~ ^[Yy] ]]; then
    sudo rm -rf "$REPO_DIR"
    echo "Deleted $REPO_DIR"
else
    echo "Kept $REPO_DIR (delete it with: sudo rm -rf $REPO_DIR)"
fi

rm -f "$SCRIPT_DIR/pihole_install.log"
rm -f "$SCRIPT_DIR/uninstall-pihole-docker.sh"
