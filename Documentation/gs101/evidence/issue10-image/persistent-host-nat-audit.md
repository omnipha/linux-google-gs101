# Persistent Host NAT & IP Forwarding Audit (Issue #10)

**Date**: 2026-11-30  
**Status**: Completed & Verified  
**Host OS**: Ubuntu 26.04.1 LTS (Resolute Raccoon)  
**Components**:
- [gs101-nat-setup.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/gs101-nat-setup.sh)
- [gs101-nat.service](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/gs101-nat.service)
- `/etc/sysctl.d/99-gs101-nat.conf`
- `/etc/systemd/system/gs101-nat.service`

---

## 1. Audit Findings & Gap Analysis

In early iterations, the host-side script `Documentation/gs101/tests/gs101-nat-setup.sh` configured:
1. `net.ipv4.ip_forward = 1` via `/etc/sysctl.d/99-gs101-nat.conf` (survived reboot).
2. Runtime `iptables` rules:
   - `iptables -t nat -A POSTROUTING -s 172.16.42.0/24 -o wlo1 -j MASQUERADE`
   - `iptables -A FORWARD -s 172.16.42.0/24 -o wlo1 -j ACCEPT`
   - `iptables -A FORWARD -i wlo1 -d 172.16.42.0/24 -m state --state RELATED,ESTABLISHED -j ACCEPT`

### The Gap:
The host running Ubuntu 26.04 LTS did not have `netfilter-persistent` installed. As a result, upon any host reboot, all runtime iptables rules were cleared from the kernel netfilter tables. The target device (`raven` at `172.16.42.1`) lost internet routing through `172.16.42.2` until the operator manually re-executed `gs101-nat-setup.sh`. Furthermore, target DNS queries directed to the gateway required transparent redirection to upstream resolvers (`1.1.1.1`).

---

## 2. Hardening & Persistence Solution

### 2.1 Systemd Persistence Service (`gs101-nat.service`)
Created a dedicated systemd oneshot unit:
```ini
[Unit]
Description=Google Tensor GS101 Host NAT and IP Forwarding
After=network.target network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/gs101-nat-setup.sh

[Install]
WantedBy=multi-user.target
```

### 2.2 Script Upgrades (`gs101-nat-setup.sh`)
Extended `Documentation/gs101/tests/gs101-nat-setup.sh` with:
- `--install-service`: Stages `/etc/systemd/system/gs101-nat.service`, reloads systemd, and enables the service in `multi-user.target`.
- `--status`: Queries `/sbin/sysctl`, sysctl file presence, systemd service state, and lists active `iptables` PREROUTING, POSTROUTING, and FORWARD rules.
- Transparent DNS redirection: `iptables -t nat -A PREROUTING -s 172.16.42.0/24 -p udp --dport 53 -j DNAT --to-destination 1.1.1.1:53`.
- Automatic fallback saving to `netfilter-persistent` or `/etc/iptables/rules.v4` if either package is present.

---

## 3. Verification Evidence

### 3.1 Service Installation
Executed:
```bash
./Documentation/gs101/tests/gs101-nat-setup.sh --install-service
```
Output:
```text
--> Installing persistent systemd service at /etc/systemd/system/gs101-nat.service ...
Created symlink '/etc/systemd/system/multi-user.target.wants/gs101-nat.service' → '/etc/systemd/system/gs101-nat.service'.
--> Successfully installed and enabled gs101-nat.service.
=== Host NAT Setup Complete ===
```

### 3.2 Status Audit
Executed:
```bash
./Documentation/gs101/tests/gs101-nat-setup.sh --status
```
Output:
```text
=== Google Tensor GS101 Host NAT Status ===
IPv4 forwarding (net.ipv4.ip_forward): 1
Sysctl config (/etc/sysctl.d/99-gs101-nat.conf): Present (# GS101 CDC-NCM host router forwarding
net.ipv4.ip_forward=1)
Systemd unit (/etc/systemd/system/gs101-nat.service): Installed and Enabled

Active NAT PREROUTING rules for 172.16.42.0/24:
1        0     0 DNAT       udp  --  *      *       172.16.42.0/24       0.0.0.0/0            udp dpt:53 to:1.1.1.1:53
Active NAT POSTROUTING rules for 172.16.42.0/24:
2      118  9512 MASQUERADE  all  --  *      wlo1    172.16.42.0/24       0.0.0.0/0           
Active FORWARD rules for 172.16.42.0/24:
4    19843 1055K ACCEPT     all  --  *      wlo1    172.16.42.0/24       0.0.0.0/0           
5    10458  146M ACCEPT     all  --  wlo1   *       0.0.0.0/0            172.16.42.0/24       state RELATED,ESTABLISHED
```

### 3.3 Dry-Run Regression Safety
All 38 tests across Suites A–J in `Documentation/gs101/tests/flash-dryrun-harness.sh` executed cleanly (38/38 PASS, 0 failures).
