#! /bin/bash
set -euo pipefail

# The whole script is one { ... } block, so bash reads all of it before running any of it.
# With `curl ... | bash`, a cut-off download is then a syntax error, not half an install.
{

GREEN="\033[32m"
NORMAL="\033[0;39m"
BOLD="\033[0;1m"
INSTALL_INIT_PATH=$(pwd)
INSTALL_LOG=$INSTALL_INIT_PATH/pihole_install.log
REPO_DIR=/srv/docker/pihole
echo "Install log: $INSTALL_LOG"

# Under `curl ... | bash` the script arrives on stdin, so nothing below may read stdin:
# apt runs non-interactively with </dev/null, keeping existing config files on upgrade.
apt_get() {
    sudo DEBIAN_FRONTEND=noninteractive apt-get -y \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
        "$@" </dev/null &>> "$INSTALL_LOG"
}

test_services() {
echo " "
echo "Test services"
echo "Google IP via cloudflared: $(dig @127.0.0.1 -p 5053 +short google.com || true)"
echo "Google IP via pihole: $(dig @127.0.0.1 +short google.com || true)"
}

echo " "
echo "Adding hard DNS Servers"
# The active wired connection: "Wired connection 1" on older images, "netplan-eth0" on newer ones.
WIRED=$(nmcli -t -f NAME,TYPE connection show --active 2>/dev/null | awk -F: '$2=="802-3-ethernet" {print $1; exit}' || true)
if [ -n "$WIRED" ]; then
    # Use only these servers (not DHCP's, which may point back at this Pi-hole), and apply now.
    sudo nmcli connection modify "$WIRED" ipv4.dns "1.1.1.1,8.8.8.8,9.9.9.9" ipv4.ignore-auto-dns yes
    WIRED_DEVICE=$(nmcli -g GENERAL.DEVICES connection show "$WIRED")
    if [ -n "$WIRED_DEVICE" ]; then
        sudo nmcli device reapply "$WIRED_DEVICE" &>> "$INSTALL_LOG"
    fi
    sleep 1
    echo "Local DNS Servers:"
    nmcli connection show "$WIRED" | grep "ipv4.dns:"
else
    echo "No active wired NetworkManager connection; leaving DNS settings alone"
fi

echo " "
echo "Running apt-get update"
apt_get update

echo " "
echo "Running apt-get dist-upgrade"
apt_get dist-upgrade

echo " "
echo "Running apt-get autoremove"
apt_get autoremove

echo " "
if [ -e "/usr/bin/dig" ]
then
    echo "Not installing dnsutils"
else
    echo "Install dnsutils"
    apt_get install dnsutils
fi

echo " "
# rfkill lives in /usr/sbin, which isn't on a normal user's PATH on Debian; run it with sudo.
if sudo sh -c "command -v rfkill" >/dev/null
then
    echo "Not installing rfkill"
else
    echo "Install rfkill"
    apt_get install rfkill
fi

echo " "
if [ -e "/usr/bin/docker" ]
then
    echo "Not installing docker"
else
    echo "Install docker"
    GET_DOCKER=$(mktemp)
    curl -fsSL https://get.docker.com -o "$GET_DOCKER"
    sudo sh "$GET_DOCKER" </dev/null &>> "$INSTALL_LOG"
    rm -f "$GET_DOCKER"
fi

echo " "
if [ -e "/usr/bin/btop" ]
then
    echo "Not installing btop"
else
    echo "Install btop"
    apt_get install btop
fi

echo " "
echo "Cloning repo, copying, moving files"
if [ -d "$REPO_DIR/.git" ]; then
    sudo git -C "$REPO_DIR" pull --ff-only &>> "$INSTALL_LOG"
else
    sudo git clone https://github.com/bbhagan/pihole "$REPO_DIR" &>> "$INSTALL_LOG"
fi
sudo cp "$REPO_DIR/pihole-docker-compose.service" /etc/systemd/system/pihole-docker-compose.service
sudo cp "$REPO_DIR/piholerfkillall.sh" /usr/local/bin/piholerfkillall.sh
sudo cp "$REPO_DIR/rfkill.service" /etc/systemd/system/rfkill.service
sudo systemctl daemon-reload
cp "$REPO_DIR/uninstall-pihole-docker.sh" .

echo " "
echo "RFKill service and starting"
echo "Before:"
sudo rfkill
sudo systemctl enable rfkill &>> "$INSTALL_LOG"
sudo systemctl restart rfkill &>> "$INSTALL_LOG"
sleep 3 #sleep is to make sure everything is totally up before testing
echo "After:"
sudo rfkill

echo " "
echo "Making a service and starting"
sudo systemctl enable pihole-docker-compose &>> "$INSTALL_LOG"
sudo systemctl restart pihole-docker-compose &>> "$INSTALL_LOG"
sudo systemctl status pihole-docker-compose --no-pager &>> "$INSTALL_LOG" || true
sudo systemctl status pihole-docker-compose --no-pager || true

echo " "
echo "Waiting for Pi-hole to answer DNS (up to 2 minutes)"
for _ in $(seq 1 60); do
    if [ -n "$(dig @127.0.0.1 +short +time=1 +tries=1 google.com 2>/dev/null || true)" ]; then break; fi
    sleep 2
done
test_services

# Pi-hole logs a random password only on its first start; later starts keep the saved one.
PASSWORD=$(sudo docker logs pihole 2>&1 | sed -n 's/.*Assigning random password: //p' | tail -n 1)

echo " "
if [ -n "$PASSWORD" ]; then
    echo -e "Pi-hole UI password:$BOLD $GREEN $PASSWORD $NORMAL"
else
    echo "Pi-hole UI password: unchanged from the earlier install (change it with: sudo docker exec -it pihole pihole setpassword)"
fi
echo "Pi-hole UI: http://127.0.0.1/admin"

exit 0
}
