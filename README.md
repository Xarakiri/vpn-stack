# VPN Stack

Set up TrustTunnel, Hysteria 2, AmneziaWG and VK TURN (SRTP) on one fresh Ubuntu VPS. A single shell script generates private client profiles, registers systemd services and configures certificate renewal for Hysteria 2. You don't need a domain.

**Test status** — Shell syntax and disposable profile generation have been checked. A complete installation on a fresh VPS still needs testing.

## Before you start

- Use Ubuntu 24.04 or 26.04 on x86-64 with systemd, cgroup v2 memory controls, Python 3, curl and `/dev/net/tun`.
- Use a directly assigned public IPv4 address. The script selects the default outbound interface and reserves `10.78.62.0/24` for AmneziaWG and `10.77.61.0/24` for VK TURN.
- Allow at least 500 MB of **available** RAM and 2.5 GB free on the filesystem containing `/var`. The AmneziaWG build uses one worker with a 320 MiB memory limit. Package installation and running services are outside that limit.
- Use a fresh host without active UFW or conflicting services. Keep SSH access open. Allow the following inbound ports in the provider firewall and any host firewall.

| Purpose | TCP | UDP |
| --- | --- | --- |
| Let's Encrypt validation and renewal | 80 | — |
| TrustTunnel | 443 | 443 |
| Hysteria 2 | — | 8443 |
| AmneziaWG | — | 51821 |
| VK TURN (SRTP) | — | 56000 |

## Install

The command runs remote code as root. Review [install.sh](install.sh) first. For repeatable installs, replace `main` with a reviewed commit SHA.

The `--agree-tos` flag accepts the [Let's Encrypt subscriber agreement](https://letsencrypt.org/repository/). Certbot registers without an email address.

```sh
curl -fsSL https://raw.githubusercontent.com/Xarakiri/vpn-stack/main/install.sh | sudo sh -s -- --agree-tos
```

From a local checkout, run `sudo sh install.sh --agree-tos`.

The script installs packages, downloads checksum-verified binaries and source archives, builds AmneziaWG, and writes services and configuration under `/opt/vpn-suite` and `/etc/systemd/system`. It enables IPv4 forwarding and adds iptables rules for both VPN interfaces. VK TURN uses a separate WireGuard backend in `/etc/wireguard/wgvk.conf`. Keep UDP 51820 closed externally. It does not configure the provider firewall.

## Connect

The script prints the links in an interactive terminal. To retrieve them later, run the command for your client and copy the entire line into its import screen.

| Client | Command | Link |
| --- | --- | --- |
| TrustTunnel | `sudo cat /root/vpn-links/trust.txt` | `tt://` |
| Happ | `sudo cat /root/vpn-links/happ.txt` | `hysteria2://` |
| AmneziaVPN | `sudo cat /root/vpn-links/amnezia.txt` | `vpn://` |

For file import, AmneziaWG can use `/root/vpn-links/iphone.conf`. The script provisions one peer. Use separate peer keys for simultaneous devices.

**Keep these files and links private.** They contain passwords or private keys. Never include them in Git commits, screenshots or issues.

### VK TURN over SRTP

The installer uses [anton48 server build 478](https://github.com/anton48/vk-turn-proxy/releases/tag/srtp-build478) in SRTP mode only. It generates a dedicated WireGuard key pair for each side. Use the matching client profile from this installation.

1. In the [VK TURN iOS client](https://github.com/anton48/vk-turn-proxy-ios/blob/main/docs/setup.md), select **SRTP** and enter a VK call link for the TURN relay.
2. Set **Proxy server** to your VPS public IPv4 address and UDP port `56000`.
3. Retrieve the private profile with `sudo cat /root/vpn-links/vkturn.conf` over SSH. In the app’s WireGuard settings, use `PrivateKey` from `[Interface]` and `PublicKey` from `[Peer]`. Leave the preshared key empty. Use address `10.77.61.2/32`, DNS `1.1.1.1`, MTU `1280` and the allowed IPs from the profile.
4. Keep `127.0.0.1:9000` as the local WireGuard endpoint when using the profile. The app handles the connection to the VPS. A standalone WireGuard client cannot reach this local endpoint without the proxy.
5. Connect and open a site. Run `sudo wg show wgvk` on the VPS and check for a recent handshake and increasing transfer counters. If SRTP connects but the handshake stays stale, check the two keys against the same client profile.

## Optional split tunneling for Russian sites

Use these client settings to open `.ru`, `.рф` (`xn--p1ai`), `.su`, `vk.com`, `yandex.com` and `yastatic.net` directly, including their subdomains. Other destinations use the VPN by default. Direct connections expose your normal IP to those sites. These rules match domain names, so they can miss apps that connect by IP or use other domains.

### Hysteria 2 in Happ

1. Import the private `hysteria2://` link from the [Connect](#connect) table.
2. Copy the entire line below and import it from the clipboard in Happ. This public [routing profile](https://www.happ.su/main/dev-docs/routing) contains only rules. Importing it replaces any profile with the same name.
3. In **Routing**, select **VPN Stack RU Direct**, enable routing and reconnect. To undo, restore your previous profile or disable routing.

```text
happ://routing/add/eyJOYW1lIjoiVlBOIFN0YWNrIFJVIERpcmVjdCIsIkdsb2JhbFByb3h5IjoidHJ1ZSIsIlJvdXRlT3JkZXIiOiJibG9jay1wcm94eS1kaXJlY3QiLCJEaXJlY3RTaXRlcyI6WyJkb21haW46cnUiLCJkb21haW46eG4tLXAxYWkiLCJkb21haW46c3UiLCJkb21haW46dmsuY29tIiwiZG9tYWluOnlhbmRleC5jb20iLCJkb21haW46eWFzdGF0aWMubmV0Il0sIkRpcmVjdElwIjpbXSwiUHJveHlTaXRlcyI6W10sIlByb3h5SXAiOltdLCJCbG9ja1NpdGVzIjpbXSwiQmxvY2tJcCI6W119
```

### TrustTunnel

In [TrustTunnel](https://github.com/TrustTunnel/TrustTunnelFlutterClient#routing-profiles), open **Routing**, create a profile in **VPN** mode and paste these lines into **Bypass**.

```text
ru
su
xn--p1ai
рф
vk.com
vk.me
userapi.com
vkuseraudio.net
vkuservideo.net
mycdn.me
ok.ru
yandex.net
yandex.com
yastatic.net
ya.ru
dzen.ru
mail.ru
wildberries.ru
wb.ru
ozon.ru
2ip.io
ozone.ru
avito.st
sberbank.com
tbank.ru
tinkoff.ru
alfabank.ru
vtb.ru
gosuslugi.ru
mos.ru
kinopoisk.ru
ivi.ru
rutube.ru
2gis.com
api.ipify.org
api64.ipify.org
api6.ipify.org
checkip.amazonaws.com
ifconfig.me
ifconfig.co
ifconfig.io
ip.mail.ru
ipv4-internet.yandex.net
ipv6-internet.yandex.net
icanhazip.com
ipv4.icanhazip.com
ipv6.icanhazip.com
ipinfo.io
ipapi.co
ip-api.com
api.myip.com
ident.me
v4.ident.me
v6.ident.me
ipwho.is
ip.sb
api.ip.sb
ipecho.net
ip.seeip.org
ip4.seeip.org
ip6.seeip.org
checkip.dyndns.org
ip.me
```

Save the profile, assign it to your imported server in **Servers** and reconnect. To undo, restore the previous routing profile.

**Check the result** — Open `ya.ru` and `example.com` in a browser. In TrustTunnel, open **Settings → Connection log** and look for **Bypass** and **Tunnel**, respectively. In Happ, check for **direct** and **proxy** in the routing logs if available.

## Check the server

```sh
sudo systemctl status vpn-trust vpn-hy vpn-awg vk-turn-proxy wg-quick@wgvk --no-pager
sudo wg show wgvk
sudo /opt/vpn-suite/awg show awg0
sudo systemctl list-timers vpn-renew.timer
sudo journalctl -u vpn-trust -u vpn-hy -u vpn-awg -u vk-turn-proxy -u wg-quick@wgvk -n 40 --no-pager
```

TrustTunnel embeds a self-signed certificate in the client profile. Hysteria uses a short-lived Let's Encrypt IP certificate. Keep TCP 80 reachable for renewal. The timer checks every six hours and restarts Hysteria after renewal.

If setup fails, inspect the first error before retrying. The script refuses to overwrite an existing installation and does not roll back partial changes. For certificate errors, check that the address belongs to the VPS and that TCP 80 is reachable from outside. For connection failures, test from a separate network and check the matching TCP or UDP port.
