#!/bin/sh
set -eu
export LC_ALL=C
export DEBIAN_FRONTEND=noninteractive
PUBLIC_KEY='__PUBLIC_KEY__'
LISTEN_PORT=__LISTEN_PORT__
EXPECTED_IP='__EXPECTED_IP__'
IFACE=wg-hs0
WGCONF=/etc/wireguard/wg-hs0.conf
test "$(id -u)" = 0 || { echo 'Root or passwordless sudo required'; exit 1; }
. /etc/os-release
case "$ID" in ubuntu|debian) :;; *) echo 'Automatic setup supports Ubuntu/Debian only'; exit 1;; esac
MAJOR=${VERSION_ID%%.*}
case "$MAJOR" in ''|*[!0-9]*) echo 'Unsupported OS version';exit 1;; esac
if [ "$ID" = ubuntu ] && [ "$MAJOR" -lt 22 ]; then echo 'Ubuntu 22.04 or newer required';exit 1;fi
if [ "$ID" = debian ] && [ "$MAJOR" -lt 12 ]; then echo 'Debian 12 or newer required';exit 1;fi
if ! command -v curl >/dev/null 2>&1; then apt-get update;apt-get install -y curl;fi
EGRESS=$(curl -4 -fsS --noproxy '*' --connect-timeout 8 --max-time 20 https://api.ipify.org)
test "$EGRESS" = "$EXPECTED_IP" || { echo "Unexpected default egress: $EGRESS; stopped before changing configuration"; exit 1; }
if [ -f "$WGCONF" ] && [ ! -f /etc/wireguard/hs-managed ]; then echo 'Existing unmanaged wg-hs0; refusing to overwrite'; exit 1; fi
if [ ! -f "$WGCONF" ]; then
    if ip -4 route | grep -q '10.203.77.'; then echo '10.203.77.0/24 address conflict'; exit 1; fi
    if ss -lun | grep -Eq "(:|\])${LISTEN_PORT}[[:space:]]"; then echo 'Requested UDP listen port is already in use'; exit 1; fi
fi
if ! command -v wg >/dev/null 2>&1 || ! command -v dnsmasq >/dev/null 2>&1 || ! command -v iptables >/dev/null 2>&1; then apt-get update; apt-get install -y wireguard-tools dnsmasq-base iptables; fi
umask 077
mkdir -p /etc/wireguard
if [ ! -f "$WGCONF" ]; then
    sysctl -n net.ipv4.ip_forward > /etc/wireguard/hs-original-forward
    wg genkey > /etc/wireguard/hs-server.key
    PRIVATE_KEY=$(cat /etc/wireguard/hs-server.key)
    cat > "$WGCONF" <<EOF
[Interface]
Address = 10.203.77.1/24
ListenPort = $LISTEN_PORT
PrivateKey = $PRIVATE_KEY
EOF
    unset PRIVATE_KEY
    touch /etc/wireguard/hs-managed
else
    CONFIG_PORT=$(awk '/^ListenPort[[:space:]]*=/{print $3;exit}' "$WGCONF")
    test "$CONFIG_PORT" = "$LISTEN_PORT" || { echo "Existing server listens on $CONFIG_PORT; change ServerListenPort in Settings.json instead of disrupting other peers"; exit 1; }
fi
cp -p "$WGCONF" "$WGCONF.portable-backup.$(date +%Y%m%d%H%M%S)"
cat > /etc/wireguard/vps-hotspot-portable-fw.sh <<'FW'
#!/bin/sh
set -eu
EGRESS_IP=__SNAT_IP__
WAN=$(ip -4 route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++)if($i=="dev"){print $(i+1);exit}}')
case "$WAN" in ''|*[!A-Za-z0-9_.:-]*) exit 1;; esac
case "$EGRESS_IP" in ''|*[!0-9.]*) exit 1;; esac
PORT=$(awk '/^ListenPort[[:space:]]*=/{print $3;exit}' /etc/wireguard/wg-hs0.conf)
apply() {
    TABLE=$1; CHAIN=$2; shift 2
    if [ "$ACTION" = up ]; then iptables -t "$TABLE" -C "$CHAIN" "$@" 2>/dev/null || iptables -t "$TABLE" -I "$CHAIN" 1 "$@";
    else while iptables -t "$TABLE" -C "$CHAIN" "$@" 2>/dev/null; do iptables -t "$TABLE" -D "$CHAIN" "$@"; done; fi
}
purge_nat() {
    iptables -t nat -S POSTROUTING 2>/dev/null | sed -n 's/^-A POSTROUTING //p' | grep -F -- '--comment vps-hotspot-portable' | while IFS= read -r rule; do
        eval "iptables -t nat -D POSTROUTING $rule" 2>/dev/null || true
    done
}
ACTION=${1:-up}
if [ "$ACTION" = up ]; then purge_nat; fi
apply nat POSTROUTING -s 10.203.77.0/24 -o "$WAN" -m comment --comment vps-hotspot-portable -j SNAT --to-source "$EGRESS_IP"
apply filter FORWARD -i wg-hs0 -o "$WAN" -s 10.203.77.0/24 -m comment --comment vps-hotspot-portable -j ACCEPT
apply filter FORWARD -i "$WAN" -o wg-hs0 -d 10.203.77.0/24 -m conntrack --ctstate ESTABLISHED,RELATED -m comment --comment vps-hotspot-portable -j ACCEPT
apply filter INPUT -p udp --dport "$PORT" -m comment --comment vps-hotspot-portable -j ACCEPT
apply filter INPUT -i wg-hs0 -d 10.203.77.1 -p udp --dport 53 -m comment --comment vps-hotspot-portable -j ACCEPT
apply filter INPUT -i wg-hs0 -d 10.203.77.1 -p tcp --dport 53 -m comment --comment vps-hotspot-portable -j ACCEPT
FW
test -n "$EXPECTED_IP" || { echo 'Settings 里的出口 IP（ExpectedIPv4）为空，无法固定 SNAT 源地址'; exit 1; }
sed -i "s|__SNAT_IP__|$EXPECTED_IP|g" /etc/wireguard/vps-hotspot-portable-fw.sh
grep -q "^EGRESS_IP=$EXPECTED_IP$" /etc/wireguard/vps-hotspot-portable-fw.sh || { echo 'SNAT 出口 IP 写入失败'; exit 1; }
chmod 700 /etc/wireguard/vps-hotspot-portable-fw.sh
if ! grep -q '^PostUp = /etc/wireguard/vps-hotspot-portable-fw.sh up$' "$WGCONF"; then
    awk '{print} /^\[Interface\]$/ {print "PostUp = /etc/wireguard/vps-hotspot-portable-fw.sh up"; print "PostDown = /etc/wireguard/vps-hotspot-portable-fw.sh down"}' "$WGCONF" > "$WGCONF.tmp"
    mv "$WGCONF.tmp" "$WGCONF"
fi
CLIENT_IP=''
CLIENT_IP=$(awk -v key="$PUBLIC_KEY" '
 /^\[Peer\]/{selected=0}
 /^[[:space:]]*PublicKey[[:space:]]*=/{value=$0;sub(/^[^=]*=/,"",value);gsub(/[[:space:]]/,"",value);selected=(value==key)}
 /^[[:space:]]*AllowedIPs[[:space:]]*=/ && selected {value=$0;sub(/^[^=]*=/,"",value);gsub(/[[:space:]]/,"",value);sub(/\/32$/,"",value);print value;exit}
' "$WGCONF")
if [ -z "$CLIENT_IP" ]; then
    for HOST in $(seq 2 254); do
        CANDIDATE=10.203.77.$HOST
        if ! grep -Fq "$CANDIDATE/32" "$WGCONF"; then CLIENT_IP=$CANDIDATE; break; fi
    done
    test -n "$CLIENT_IP" || { echo 'Client address pool exhausted'; exit 1; }
    printf '\n[Peer]\nPublicKey = %s\nAllowedIPs = %s/32\n' "$PUBLIC_KEY" "$CLIENT_IP" >> "$WGCONF"
fi
chmod 600 "$WGCONF"
printf 'net.ipv4.ip_forward=1\n' > /etc/sysctl.d/91-vps-hotspot.conf
sysctl -p /etc/sysctl.d/91-vps-hotspot.conf
systemctl enable "wg-quick@$IFACE.service"
if systemctl is-active --quiet "wg-quick@$IFACE.service"; then wg set "$IFACE" peer "$PUBLIC_KEY" allowed-ips "$CLIENT_IP/32";
else systemctl start "wg-quick@$IFACE.service"; fi
/etc/wireguard/vps-hotspot-portable-fw.sh up
if [ ! -f /etc/wireguard/hs-dns.conf ]; then
    cat > /etc/wireguard/hs-dns.conf <<'DNS'
port=53
interface=wg-hs0
listen-address=10.203.77.1
bind-dynamic
no-resolv
no-hosts
server=1.1.1.1
server=9.9.9.9
cache-size=256
DNS
fi
if [ ! -f /etc/systemd/system/vps-hotspot-dns.service ]; then
    cat > /etc/systemd/system/vps-hotspot-dns.service <<'SERVICE'
[Unit]
Description=Dedicated WireGuard hotspot DNS
After=wg-quick@wg-hs0.service
Requires=wg-quick@wg-hs0.service
[Service]
ExecStart=/usr/sbin/dnsmasq --keep-in-foreground --conf-file=/etc/wireguard/hs-dns.conf
Restart=on-failure
[Install]
WantedBy=multi-user.target
SERVICE
fi
systemctl daemon-reload
systemctl enable --now vps-hotspot-dns.service
systemctl is-active --quiet vps-hotspot-dns.service
printf '\nPORTABLE_CLIENT_IP=%s\n' "$CLIENT_IP"
printf 'PORTABLE_SERVER_PUBLIC_KEY='; wg show "$IFACE" public-key
printf 'PORTABLE_SERVER_EGRESS=%s\n' "$EGRESS"
printf 'PORTABLE_SETUP_DONE\n'
