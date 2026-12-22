# VPN Stack

Set up TrustTunnel, Hysteria 2 and AmneziaWG on one fresh Ubuntu VPS. A single shell script generates private client profiles, registers systemd services and configures certificate renewal for Hysteria 2. You don't need a domain.

**Test status** — Shell syntax and disposable profile generation have been checked. A complete installation on a fresh VPS still needs testing.

## Before you start

- Use Ubuntu 24.04 or 26.04 on x86-64 with systemd, cgroup v2 memory controls, Python 3, curl and `/dev/net/tun`.
- Use a directly assigned public IPv4 address. The script selects the default outbound interface and reserves `10.78.62.0/24` for AmneziaWG.
- Allow at least 500 MB of **available** RAM and 2.5 GB free on the filesystem containing `/var`. The AmneziaWG build uses one worker with a 320 MiB memory limit. Package installation and running services are outside that limit.
- Use a fresh host without active UFW or conflicting services. Keep SSH access open. Allow the following inbound ports in the provider firewall and any host firewall.

| Purpose | TCP | UDP |
| --- | --- | --- |
| Let's Encrypt validation and renewal | 80 | — |
| TrustTunnel | 443 | 443 |
| Hysteria 2 | — | 8443 |
| AmneziaWG | — | 51821 |

## Install

Replace `OWNER` with the GitHub account or organization hosting this repository. Change `vpn-stack` if you renamed the repository. The command runs remote code as root. Review [install.sh](install.sh) first. For repeatable installs, replace `main` with a reviewed commit SHA.

The `--agree-tos` flag accepts the [Let's Encrypt subscriber agreement](https://letsencrypt.org/repository/). Certbot registers without an email address.

```sh
curl -fsSL https://raw.githubusercontent.com/OWNER/vpn-stack/main/install.sh | sudo sh -s -- --agree-tos
```

From a local checkout, run `sudo sh install.sh --agree-tos`.

The script installs packages, downloads checksum-verified binaries and source archives, builds AmneziaWG, and writes services and configuration under `/opt/vpn-suite` and `/etc/systemd/system`. It enables IPv4 forwarding and adds iptables rules for the AmneziaWG interface. It does not configure the provider firewall.

## Connect

The script prints the links in an interactive terminal. To retrieve them later, run the command for your client and copy the entire line into its import screen.

| Client | Command | Link |
| --- | --- | --- |
| TrustTunnel | `sudo cat /root/vpn-links/trust.txt` | `tt://` |
| Happ | `sudo cat /root/vpn-links/happ.txt` | `hysteria2://` |
| AmneziaVPN | `sudo cat /root/vpn-links/amnezia.txt` | `vpn://` |

For file import, AmneziaWG can use `/root/vpn-links/iphone.conf`. The script provisions one peer. Use separate peer keys for simultaneous devices.

**Keep these files and links private.** They contain passwords or private keys. Never include them in Git commits, screenshots or issues.

## Check the server

```sh
sudo systemctl status vpn-trust vpn-hy vpn-awg --no-pager
sudo /opt/vpn-suite/awg show awg0
sudo systemctl list-timers vpn-renew.timer
sudo journalctl -u vpn-trust -u vpn-hy -u vpn-awg -n 40 --no-pager
```

TrustTunnel embeds a self-signed certificate in the client profile. Hysteria uses a short-lived Let's Encrypt IP certificate. Keep TCP 80 reachable for renewal. The timer checks every six hours and restarts Hysteria after renewal.

If setup fails, inspect the first error before retrying. The script refuses to overwrite an existing installation and does not roll back partial changes. For certificate errors, check that the address belongs to the VPS and that TCP 80 is reachable from outside. For connection failures, test from a separate network and check the matching TCP or UDP port.
