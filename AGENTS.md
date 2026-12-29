# Deploying VPN Stack

Use this guide when asked to deploy the stack. Read [README.md](README.md) for client setup and review [install.sh](install.sh) at the revision you intend to deploy. The installer provisions all four services on a fresh host. It has no upgrade, single-service or rollback mode.

## Identify the target

Use the server named by the user. With Rex, run `rex hosts`, select the registered label and use `rex -S "$host"` with explicit session and block IDs. Confirm the remote hostname and public IP before making changes. Keep an independent management connection open.

Run these checks **on the VPS** with root privileges. They do not change the host.

```sh
hostname
cat /etc/os-release
uname -m
ip -4 route get 1.1.1.1
ip -4 route
ss -lntup
df -h /var
grep MemAvailable /proc/meminfo
cat /sys/fs/cgroup/cgroup.controllers
ls -ld /dev/net/tun /run/systemd/system
systemctl list-unit-files 'vpn-*' 'vk-turn-proxy*' 'wg-quick@*' 'awg*'
if command -v ufw >/dev/null; then ufw status; fi
```

- Require Ubuntu 24.04 or 26.04 amd64, systemd, cgroup v2 with memory control, TUN, Python 3, curl, a directly assigned public IPv4, over 500000 KiB available RAM and over 2500000 KiB free under /var.
- Check for subnet conflicts with `10.78.62.0/24` and `10.77.61.0/24`. Reserve TCP 80 and 443 and UDP 443, 8443, 51821 and 56000. Verify ingress in the provider firewall and preserve SSH access. Leave TCP 80 reachable for certificate renewal. UDP 51820 must be free locally and closed externally.
- If UFW is active, ports conflict, or an installation already exists, follow **Existing servers** below. Preserve firewall rules and credentials.

## Fresh installation

1. Confirm the user has authorized acceptance of the Let's Encrypt subscriber agreement. The installer passes `--agree-tos` to Certbot and registers without email.
2. In the local checkout, run `git status --short`, `git rev-parse HEAD`, `sh -n install.sh` and `shasum -a 256 install.sh`. Record the reviewed revision and checksum. Account for any local edits.
3. On the VPS, create a private staging directory with `mktemp -d`. Set local `stage` to that returned path. With Rex, transfer the reviewed file using `rex -S "$host" cp install.sh ":$stage/install.sh"`. On the VPS, change into the staging directory and compare `sha256sum install.sh` with the local checksum. Stop on mismatch.
4. Run the following in that directory. Redirect output because the installer prints private import links on a terminal. Wait for completion and check the exit status.

```sh
sudo sh -c 'umask 077; exec sh ./install.sh --agree-tos >./install.log 2>&1'
```

On failure, inspect the first error privately. Check certificate issuance, package downloads, build limits and service logs as appropriate. The installer can leave partial state. Inventory changes before retrying and keep the log private.

## Verify the deployment

Run as root on the VPS. Each unit should be active, forwarding should be 1, and the renewal timer should have a next run.

```sh
for unit in vpn-trust vpn-hy vpn-awg wg-quick@wgvk vk-turn-proxy vpn-renew.timer; do
    printf '%s ' "$unit"
    systemctl is-active "$unit"
done
systemctl list-timers vpn-renew.timer --no-pager
sysctl net.ipv4.ip_forward
ss -lntup
/opt/vpn-suite/awg show awg0 listen-port
wg show wgvk listen-port
stat -c '%a %n' /root/vpn-links /root/vpn-links/* /etc/wireguard/wgvk.conf
```

Expect AmneziaWG on 51821 and WireGuard on 51820. TCP 80 can be idle between renewals. Profile directories should be owner-only and private files mode 600.

Test each requested client from an external network. Open an HTTPS site routed through the VPN and verify the exit IP matches the VPS. Report any untested clients separately.

For VK TURN, use **SRTP**, a VK call link, the VPS address on UDP 56000 and the matching `vkturn.conf`. Leave the preshared key empty. The client-local endpoint is `127.0.0.1:9000`. The proxy forwards to `127.0.0.1:51820` on the VPS.

- Check `journalctl -u vk-turn-proxy -n 40 --no-pager` for SRTP sessions. If absent, check the relay, mode and UDP ingress.
- During a client request, compare `wg show wgvk latest-handshakes` and `wg show wgvk transfer` before and after. If SRTP connects but WireGuard stays stale, check the peer keys and backend port.
- If counters rise but sites fail, inspect DNS, forwarding, MTU and the FORWARD and NAT POSTROUTING counters. A successful SRTP handshake alone does not establish web connectivity.

## Existing servers

Inspect the running units, binary paths, interfaces, routes and profile locations first. Older standalone deployments may use `/opt/vk-turn-proxy` and `/root/vkturn.conf`. Do not run the fresh installer over them. For an authorized update, save root-only backups of affected files, preserve peer keys, check release hashes against the reviewed installer, and restart only affected units. Reload systemd after unit changes. If verification regresses, restore the backed-up files and previous service state, then repeat the checks.

## Handoff

Report the target, revision, services, ports, checks performed and any remaining failures. Give the user the private profile paths from the README. Transfer requested profiles through a private channel with owner-only permissions. Keep keys, import links, VK call URLs and raw logs out of Git and public output. Remove only staging files created for this deployment after successful verification.
