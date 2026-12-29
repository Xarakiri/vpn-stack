#!/bin/sh
# Fresh Ubuntu 24.04/26.04 amd64 VPS with systemd, public IPv4 and /dev/net/tun.
# curl -fsSL https://raw.githubusercontent.com/Xarakiri/vpn-stack/main/install.sh | sudo sh -s -- --agree-tos
# --agree-tos accepts Let's Encrypt's subscriber agreement for IP certificates.
# Open TCP 80,443 and UDP 443,8443,51821,56000 at your cloud firewall.
# No private keys are uploaded. Client links are saved under /root/vpn-links.
set -eu
die() { echo "vpn-stack: $*" >&2; exit 1; }
fetch() {
    curl -qfsSL --proto '=https' --proto-redir '=https' --retry 3 "$1" -o "$2"
    printf '%s  %s\n' "$3" "$2" | sha256sum -c -
}
build() {
    cd "$work"
    echo "Building AmneziaWG with 320 MiB memory limit"
    fetch https://github.com/TrustTunnel/TrustTunnel/releases/download/v1.3.1/trusttunnel-v1.3.1-linux-x86_64.tar.gz tt.tgz 29fd330eafab37eb8ab668dcbd57aa8f99b46e26b268e5dc9b416a483fadca97
    tar xzf tt.tgz --strip-components=1 trusttunnel-v1.3.1-linux-x86_64/trusttunnel_endpoint
    fetch https://github.com/HyNetworks/hysteria/releases/download/app/v2.14.1/hysteria-linux-amd64 hysteria 365d2ad2c8c3c5318930ed85f9ed2c204154af4159da327d44253f66fc200115
    fetch https://github.com/anton48/vk-turn-proxy/releases/download/srtp-build478/server-linux-amd64 vk-turn-proxy 21b4c5e02c8b6658521d17ecbbc2f25487b2cd9f863a7ff70a0a66783af63e98
    fetch https://go.dev/dl/go1.26.12.linux-amd64.tar.gz go.tgz 625e6b3f7170876645a980a9c5813c1bba8b3182ba2d06f002b8dcbb599b9f1f
    fetch https://codeload.github.com/amnezia-vpn/amneziawg-go/tar.gz/1015ffbe5c7c17b1911521bdd9c8f63b8bfc5c11 engine.tgz 62a399236a21b3b7e36d377e01719eb5fb5d66fbebbf945d647dcbe19d0790d7
    fetch https://codeload.github.com/amnezia-vpn/amneziawg-tools/tar.gz/ee0f0a9aa34ff0a0da4b3433b9512781cfe02843 tools.tgz 22438f231d39ea27e4bdc69707ec3103357f3cecc9ad3eecba18a61e5b39c9b9
    tar xzf go.tgz
    mkdir engine tools
    tar xzf engine.tgz --strip-components=1 -C engine
    tar xzf tools.tgz --strip-components=1 -C tools
    # Limit the entire compiler process tree. A failed build stops before activation.
    systemd-run --quiet --wait --pipe --collect --working-directory="$work" \
        -p MemoryMax=320M -p MemorySwapMax=256M -p CPUQuota=75% \
        -p Nice=15 -p OOMScoreAdjust=900 /bin/sh -ec '
        export GOMAXPROCS=1 GOMEMLIMIT=160MiB GOTOOLCHAIN=local GOPATH="$PWD/gopath" GOCACHE="$PWD/cache"
        make -j1 -C tools/src
        cd engine
        ../go/bin/go build -mod=readonly -p 1 -o ../amneziawg-go .
    ' </dev/null
}
trust() {
    cd "$base/trust"
    # Use a dummy password for the wizard so no real secret appears in argv.
    "$base/trusttunnel_endpoint" --setup-wizard -m non-interactive -a 0.0.0.0:443 \
        -c client:placeholder -n vpn.invalid --lib-settings vpn.toml \
        --hosts-settings hosts.toml --cert-type self-signed >/dev/null
    pass=$(openssl rand -hex 24)
    printf '[[client]]\nusername = "client"\npassword = "%s"\n' "$pass" >credentials.toml
    sed -i 's/^ipv6_available = true/ipv6_available = false/' vpn.toml
    "$base/trusttunnel_endpoint" vpn.toml hosts.toml -c client -a "$ip" -f deeplink >"$work/tt"
    sed -n '/^tt:\/\//{p;q;}' "$work/tt" >"$links/trust.txt"
    test -s "$links/trust.txt"
}
hysteria() {
    pass=$(openssl rand -hex 24)
    cat >"$base/hy.yaml" <<EOF
listen: 0.0.0.0:8443
tls:
  cert: /run/credentials/vpn-hy.service/cert.pem
  key: /run/credentials/vpn-hy.service/key.pem
auth:
  type: password
  password: "$pass"
acl:
  inline:
    - reject(127.0.0.0/8)
    - reject(10.0.0.0/8)
    - reject(172.16.0.0/12)
    - reject(192.168.0.0/16)
    - reject(100.64.0.0/10)
    - reject(169.254.0.0/16)
    - reject($ip)
    - reject(::/0)
EOF
    printf 'hysteria2://%s@%s:8443/?sni=%s#Happ-HY2\n' "$pass" "$ip" "$ip" >"$links/happ.txt"
}
wireguard_profiles() {
    python3 - "$base" "$links" "$ip" "$nic" <<'PY'
import base64, json, secrets, struct, subprocess, sys, zlib
from pathlib import Path
base, links, ip, nic = sys.argv[1:]
def key(cmd='genkey', value=''):
    return subprocess.check_output([base+'/awg',cmd],input=value+'\n',text=True).strip()
server, client, psk = key(), key(), key('genpsk')
server_pub = key('pubkey',server)
params = dict(Jc='4',Jmin='40',Jmax='600',S1='73',S2='91',S3='32',S4='12')
for i in range(1,5):
    params['H'+str(i)] = str(i*400000000+secrets.randbelow(350000000))
opts = ''.join(f'{k} = {v}\n' for k,v in params.items())
def firewall(peer, local_port=None):
    rules = [
        '-I INPUT -i %i -j DROP',
        '-I FORWARD -i %i -j DROP',
        f'-I FORWARD -i %i -o {nic} -s {peer}/32 -j ACCEPT',
        f'-I FORWARD -i {nic} -o %i -d {peer}/32 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT',
        f'-t nat -A POSTROUTING -s {peer}/32 -o {nic} -j MASQUERADE']
    if local_port:
        rules.append(f'-I INPUT ! -i lo -p udp --dport {local_port} -j DROP')
    for net in ('10.0.0.0/8','172.16.0.0/12','192.168.0.0/16','169.254.0.0/16','100.64.0.0/10'):
        rules.append(f'-I FORWARD -i %i -d {net} -j DROP')
    hooks = ''.join(f'PostUp = iptables -w {r}\n' for r in rules)
    hooks += ''.join('PostDown = iptables -w '+r.replace('-I ','-D ').replace('-A ','-D ')+'\n' for r in reversed(rules))
    return hooks

hooks = firewall('10.78.62.2')
Path(base,'awg0.conf').write_text(f"""[Interface]
PrivateKey = {server}
Address = 10.78.62.1/24
ListenPort = 51821
MTU = 1280
{opts}{hooks}
[Peer]
PublicKey = {key('pubkey',client)}
PresharedKey = {psk}
AllowedIPs = 10.78.62.2/32
""")
raw = f"""[Interface]
PrivateKey = {client}
Address = 10.78.62.2/32
DNS = 1.1.1.1, 1.0.0.1
MTU = 1280
{opts}
[Peer]
PublicKey = {server_pub}
PresharedKey = {psk}
Endpoint = {ip}:51821
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
"""
Path(links,'iphone.conf').write_text(raw)
def dump(obj):
    return json.dumps(obj,separators=(',',':'))
inner = dict(**params,allowed_ips=['0.0.0.0/0','::/0'],client_ip='10.78.62.2',client_ipv6='',
             client_priv_key=client,psk_key=psk,config=raw,hostName=ip,mtu='1280',
             persistent_keep_alive='25',port=51821,server_pub_key=server_pub)
awg = dict(isThirdPartyConfig=True,last_config=dump(inner),port='51821',protocol_version='2',transport_proto='udp')
payload = dump(dict(containers=[dict(awg=awg,container='amnezia-awg')],defaultContainer='amnezia-awg',
                    description='AmneziaWG',dns1='1.1.1.1',dns2='1.0.0.1',hostName=ip)).encode()
encoded = base64.urlsafe_b64encode(struct.pack('>I',len(payload))+zlib.compress(payload,9))
Path(links,'amnezia.txt').write_text('vpn://'+encoded.decode().rstrip('=')+'\n')
# Independent standard WireGuard peer behind the SRTP listener.
def wg_key(cmd='genkey', value=''):
    return subprocess.check_output(['wg',cmd],input=value+'\n',text=True).strip()
vk_server, vk_client = wg_key(), wg_key()
Path(base,'wgvk.conf').write_text(f"""[Interface]
PrivateKey = {vk_server}
Address = 10.77.61.1/24
ListenPort = 51820
{firewall('10.77.61.2', 51820)}
[Peer]
PublicKey = {wg_key('pubkey',vk_client)}
AllowedIPs = 10.77.61.2/32
""")
Path(links,'vkturn.conf').write_text(f"""[Interface]
PrivateKey = {vk_client}
Address = 10.77.61.2/32
DNS = 1.1.1.1
MTU = 1280

[Peer]
PublicKey = {wg_key('pubkey',vk_server)}
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = 127.0.0.1:9000
PersistentKeepalive = 25
""")
PY
}
units() {
    cat >"$units/vk-turn-proxy.service" <<EOF
[Unit]
Description=VK TURN proxy (SRTP)
Requires=wg-quick@wgvk.service
After=wg-quick@wgvk.service
[Service]
DynamicUser=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
NoNewPrivileges=yes
ExecStart=$base/vk-turn-proxy -srtp -listen 0.0.0.0:56000 -connect 127.0.0.1:51820
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
    cat >"$units/vpn-trust.service" <<EOF
[Unit]
After=network-online.target
Wants=network-online.target
[Service]
User=vpntrust
AmbientCapabilities=CAP_NET_BIND_SERVICE
WorkingDirectory=$base/trust
ExecStart=$base/trusttunnel_endpoint vpn.toml hosts.toml
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
    cat >"$units/vpn-hy.service" <<EOF
[Unit]
After=network-online.target
Wants=network-online.target
[Service]
DynamicUser=yes
LoadCredential=hy.yaml:$base/hy.yaml
LoadCredential=cert.pem:/etc/letsencrypt/live/$ip/fullchain.pem
LoadCredential=key.pem:/etc/letsencrypt/live/$ip/privkey.pem
ExecStart=$base/hysteria server -c %d/hy.yaml --disable-update-check
ProtectSystem=strict
ProtectHome=yes
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
    cat >"$units/vpn-awg.service" <<EOF
[Unit]
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
RemainAfterExit=yes
Environment=PATH=$base:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin
ExecStart=$base/awg-quick up $base/awg0.conf
ExecStop=$base/awg-quick down $base/awg0.conf
[Install]
WantedBy=multi-user.target
EOF
    cat >"$units/vpn-renew.service" <<EOF
[Service]
Type=oneshot
ExecStart=$base/acme/bin/certbot renew --cert-name $ip --non-interactive --deploy-hook "systemctl restart vpn-hy.service"
EOF
    cat >"$units/vpn-renew.timer" <<'EOF'
[Timer]
OnCalendar=*-*-* 00,06,12,18:00:00
RandomizedDelaySec=15min
Persistent=true
[Install]
WantedBy=timers.target
EOF
}
main() {
    [ "${1:-}" = --agree-tos ] || die 'Read the Let’s Encrypt subscriber agreement. To accept, use sh -s -- --agree-tos'
    [ "$(id -u)" = 0 ] || die 'Run with sudo sh'
    [ "$(uname -m)" = x86_64 ] || die 'Requires amd64'
    umask 022
    . /etc/os-release
    case "$ID:$VERSION_ID" in ubuntu:24.04|ubuntu:26.04) ;; *) die 'Requires Ubuntu 24.04 or 26.04';; esac
    [ -c /dev/net/tun ] && [ -d /run/systemd/system ] && [ -f /sys/fs/cgroup/cgroup.controllers ] || die 'Requires systemd, cgroup v2 and TUN'
    grep -qw memory /sys/fs/cgroup/cgroup.controllers || die 'Memory controller unavailable'
    base=/opt/vpn-suite
    links=/root/vpn-links
    units=/etc/systemd/system
    exec 9>/run/vpn-suite.lock
    flock -n 9 || die 'Another setup is running'
    for path in "$base" "$links" "$units"/vpn-trust.service "$units"/vpn-hy.service "$units"/vpn-awg.service "$units"/vk-turn-proxy.service "$units"/vpn-renew.* /etc/sysctl.d/90-vpn-suite.conf; do
        [ ! -e "$path" ] || die "Already exists: $path. Refusing to overwrite."
    done
    if id vpntrust >/dev/null 2>&1 || ip link show awg0 >/dev/null 2>&1; then die 'Existing vpntrust user or awg0'; fi
    if ip link show wgvk >/dev/null 2>&1 || [ -e /etc/wireguard/wgvk.conf ]; then die 'Existing wgvk'; fi
    [ -z "$(ss -H -lnt 'sport = :443 or sport = :80')" ] || die 'TCP 80 or 443 busy'
    [ -z "$(ss -H -lun 'sport = :443 or sport = :8443 or sport = :51821 or sport = :51820 or sport = :56000')" ] || die 'UDP port busy'
    for subnet in 10.78.62.0/24 10.77.61.0/24; do
        [ -z "$(ip -4 route show root "$subnet")" ] || die "Existing route inside VPN network"
        [ -z "$(ip -4 route show match "$subnet" | grep -v '^default ')" ] || die 'VPN network overlaps a route'
    done
    ip=$(ip -4 route get 1.1.1.1 | awk '/src/{for(i=1;i<NF;i++) if($i=="src"){print $(i+1);exit}}')
    nic=$(ip -4 route get 1.1.1.1 | awk '/dev/{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1);exit}}')
    case "$nic" in ''|*[!a-zA-Z0-9_.-]*) die 'Invalid WAN interface';; esac
    python3 -c 'import ipaddress,sys;sys.exit(not ipaddress.IPv4Address(sys.argv[1]).is_global)' "$ip" || die 'Requires a directly assigned public IPv4'
    [ ! -e "/etc/letsencrypt/live/$ip" ] || die 'Existing IP certificate'
    [ "$(df -Pk /var | awk 'END{print $4}')" -gt 2500000 ] || die 'Need 2.5 GB free'
    [ "$(awk '/MemAvailable:/{print $2}' /proc/meminfo)" -ge 500000 ] || die 'Need 500 MB available RAM'
    if command -v ufw >/dev/null && LC_ALL=C ufw status | grep -q '^Status: active'; then
        die 'Active UFW detected. This script targets a fresh VPS without a host firewall.'
    fi
    export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
    apt-get update -qq </dev/null
    apt-get install -y --no-install-recommends ca-certificates curl python3-venv openssl iproute2 iptables wireguard-tools make gcc libc6-dev </dev/null
    work=$(mktemp -d /var/tmp/vpn-suite.XXXXXXXX)
    trap 'rm -rf -- "$work"' EXIT
    build
    install -d -m755 "$base"
    python3 -m venv "$base/acme"
    "$base/acme/bin/pip" install --no-cache-dir --only-binary=:all: 'certbot==5.12.1'
    "$base/acme/bin/certbot" certonly --standalone --ip-address "$ip" --required-profile shortlived \
        --non-interactive --agree-tos --register-unsafely-without-email
    install -m755 trusttunnel_endpoint hysteria amneziawg-go vk-turn-proxy "$base/"
    install -m755 tools/src/wg "$base/awg"
    install -m755 tools/src/wg-quick/linux.bash "$base/awg-quick"
    install -d -m700 "$base/trust" "$links"
    umask 077
    trust
    hysteria
    wireguard_profiles
    install -m600 "$base/wgvk.conf" /etc/wireguard/wgvk.conf
    rm "$base/wgvk.conf"
    useradd --system --no-create-home --shell /usr/sbin/nologin vpntrust
    chown -R vpntrust "$base/trust"
    umask 022
    units
    echo 'net.ipv4.ip_forward = 1' >/etc/sysctl.d/90-vpn-suite.conf
    sysctl -p /etc/sysctl.d/90-vpn-suite.conf
    systemctl daemon-reload
    systemctl enable --now vpn-trust.service vpn-hy.service vpn-awg.service vk-turn-proxy.service vpn-renew.timer
    sleep 3
    for service in vpn-trust.service vpn-hy.service vpn-awg.service vk-turn-proxy.service vpn-renew.timer; do
        systemctl is-active --quiet "$service" || die "Check journalctl -u $service"
    done
    "$base/awg" show awg0 listen-port | grep -qx 51821 || die 'AWG not listening'
    wg show wgvk listen-port | grep -qx 51820 || die 'VK WireGuard not listening'
    [ -n "$(ss -H -lun 'sport = :56000')" ] || die 'SRTP not listening'
    echo "VK TURN: SRTP at $ip:56000, private WireGuard profile $links/vkturn.conf"
    echo "Private import links saved in $links. View with sudo cat /root/vpn-links/{trust,happ,amnezia}.txt"
    if [ -t 1 ]; then cat "$links"/*.txt; fi
}
# Only start after the complete function definitions have arrived over the pipe.
main "$@"
