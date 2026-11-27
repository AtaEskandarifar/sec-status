# sec-status

**SEPHIROTH CYBER-DEFENSE OPERATIONS CENTER**
A single-file Linux security monitoring dashboard written in Bash.

```
  ███████╗███████╗██████╗ ██╗  ██╗
  ██╔════╝██╔════╝██╔══██╗██║  ██║
  ███████╗█████╗  ██████╔╝███████║
  ╚════██║██╔══╝  ██╔═══╝ ██╔══██║
  ███████║███████╗██║     ██║  ██║
  ╚══════╝╚══════╝╚═╝     ╚═╝  ╚═╝
```

| | |
|---|---|
| **Version** | 2.1.1 |
| **Author** | Ata Eskandarifar (sephiroth) |
| **License** | MIT |
| **Language** | Bash 4.0+ |
| **Platform** | Debian / Ubuntu / RHEL / Arch (systemd) |

---

## Table of Contents

1. [What it does](#1-what-it-does)
2. [What it does NOT do](#2-what-it-does-not-do)
3. [Requirements](#3-requirements)
4. [Installation](#4-installation)
5. [Quick start](#5-quick-start)
6. [Command-line reference](#6-command-line-reference)
7. [Understanding each section](#7-understanding-each-section)
8. [Configuration & tuning](#8-configuration--tuning)
9. [Getting the best results — hardening checklist](#9-getting-the-best-results--hardening-checklist)
10. [Logging and automation](#10-logging-and-automation)
11. [Troubleshooting](#11-troubleshooting)
12. [Security notes](#12-security-notes)
13. [Files installed & removal](#13-files-installed--removal)

---

## 1. What it does

`sec-status` collects security-relevant state from your machine and prints it as a
single, readable, colour-coded dashboard. It is a **read-only observer** — it never
changes your firewall, never bans an IP, never edits a config file.

It reports on nine areas:

| # | Section | Data source |
|---|---------|-------------|
| 01 | System information | `hostname`, `/etc/os-release`, `uname`, `/proc/loadavg` |
| 02 | Resource usage | `/proc/stat`, `/proc/meminfo`, `df -hP /` |
| 03 | Security services | `systemctl is-active` |
| 04 | Fail2ban jails & bans | `fail2ban-client status` |
| 05 | Listening sockets | `ss -H -lntup` |
| 06 | Firewall events | `ufw.log` → `journalctl -k` → `kern.log` |
| 07 | AppArmor profiles | `aa-status` |
| 08 | Kernel security | lockdown, SELinux, ASLR |
| 09 | Summary | aggregated verdict |

**Typical use cases**

- Daily "is my server healthy?" glance over SSH.
- Leaving `--watch` open in a `tmux` pane on a jump host.
- Capturing a snapshot before/after a hardening change.
- A lightweight alternative to a full SIEM on a small VPS.

---

## 2. What it does NOT do

Be clear about the boundary, so you don't rely on it for the wrong thing:

- ❌ It is **not** an IDS/IPS. It does not detect intrusions; it displays counters
  that other tools (fail2ban, ufw, AppArmor) already produced.
- ❌ It does **not** alert. There is no email, webhook, or exit-code-on-failure.
  (See [§10](#10-logging-and-automation) for how to add alerting yourself.)
- ❌ It does **not** remediate. Nothing is blocked, killed, or restarted.
- ❌ It does **not** keep history. Each run is a fresh snapshot; `--watch` overwrites
  the screen. Persist output yourself if you need a timeline.
- ❌ It is **not** a compliance scanner. It shows state, not policy compliance.

---

## 3. Requirements

### 3.1 Mandatory

These are checked at startup by `check_dependencies()`; the script exits if any is missing:

```
awk  sed  grep  date  sleep  df  hostname  uname  tail  head  cut  tr
```

All of them ship with `coreutils`/`gawk`/`sed` on every mainstream distribution.

### 3.2 Optional (each enables one section)

| Tool | Package | Enables |
|------|---------|---------|
| `systemctl` | systemd | §03, §09 service state |
| `fail2ban-client` | `fail2ban` | §04 |
| `ss` | `iproute2` | §05 |
| `journalctl` | systemd | §06 fallback source |
| `aa-status` | `apparmor-utils` | §07 |
| `getenforce` | `selinux-utils` | §08 SELinux line |
| `sudo` | `sudo` | privilege elevation |

Install the full set on Debian/Ubuntu:

```bash
sudo apt update
sudo apt install -y fail2ban iproute2 apparmor apparmor-utils sudo
```

On RHEL/Fedora/Rocky:

```bash
sudo dnf install -y fail2ban iproute policycoreutils sudo
```

### 3.3 Privileges

Several data sources are root-only:

- `ss -p` — process names on sockets
- `fail2ban-client status` — reads `/var/run/fail2ban/fail2ban.sock`
- `aa-status` — reads `/sys/kernel/security/apparmor/`
- `tail /var/log/ufw.log` — log files are `640 root:adm`
- `journalctl -k` — kernel log

The script handles this gracefully: it tries `sudo -v` once at startup, then uses
`sudo -n` (non-interactive) for every privileged call. If elevation fails, it keeps
running and simply shows less. **For the complete picture, run it with `sudo`.**

---

## 4. Installation

Two supported paths: the **installer** (recommended — handles sudoers, docs, backups,
tuning and uninstall) or a **manual copy** if you want nothing but the script on disk.

### 4.1 With the installer (recommended)

The repository ships two files:

```
sec-status/
├── installer.sh      # installer / upgrader / uninstaller
├── sec-status.sh     # the tool itself
└── README.md         # this document (installed automatically if non-empty)
```

`installer.sh` must sit **next to** `sec-status.sh` — it looks for the script in its own
directory (`sec-status.sh`, `sec-status`, or `bin/sec-status.sh`).

```bash
cd sec-status/
chmod +x installer.sh
sudo ./installer.sh
```

That single command performs, in order:

| Step | Effect |
|---|---|
| Syntax check | `bash -n sec-status.sh` — aborts if the source is broken |
| Dependency check | Verifies `awk sed grep date sleep df hostname uname tail head cut tr`; reports optional tools |
| Backup | Existing binary → `/usr/local/bin/sec-status.bak.YYYYMMDD-HHMMSS` |
| Install | `install -m 0755 -o root -g root` → `/usr/local/bin/sec-status` |
| Docs | `README.md` → `/usr/local/share/doc/sec-status/README.md` |
| Log dir | Creates `/var/log/sec-status` (`0750 root:adm`) — non-fatal if it fails |
| Sudoers | Writes `/etc/sudoers.d/sec-status`, validated with `visudo -cf` |
| Verification | Runs `--version` and `--help` on the installed copy |

#### Installer actions

```bash
sudo ./installer.sh install     # install or upgrade (default action)
sudo ./installer.sh upgrade     # same, but fails if nothing is installed yet
sudo ./installer.sh status      # what is installed, and from where in $PATH
sudo ./installer.sh verify      # post-install health checks only
sudo ./installer.sh uninstall   # remove binary, sudoers rule and docs
```

#### Installer options

| Option | Meaning |
|---|---|
| `--prefix DIR` | Install prefix (default `/usr/local`) → binary in `DIR/bin` |
| `--tune KEY=VALUE` | Patch a tuning constant in the installed copy (repeatable) |
| `--no-sudoers` | Skip `/etc/sudoers.d/sec-status` |
| `--no-logdir` | Skip `/var/log/sec-status` |
| `--no-docs` | Skip documentation |
| `--force` | Overwrite a target that is not `sec-status`; also removes the log dir on uninstall |
| `--dry-run` | Print every action, change nothing |
| `--no-color` | Disable ANSI colours |
| `--version`, `--help` | Metadata |

`--tune` accepts exactly four keys, validated **before** anything is written:

```bash
sudo ./installer.sh install \
    --tune MAX_SOCKETS=25 \
    --tune MAX_FIREWALL_EVENTS=20 \
    --tune REFRESH_INTERVAL=10
```

Values must be integers ≥ 1. After patching, the installer re-runs `bash -n` on the
installed file, so a bad edit can never leave you with a broken tool.

#### Safety guarantees

- **Refuses to clobber foreign files.** Before overwriting, it greps the target for
  `APP_NAME="sec-status"`. If the file is something else, it stops and tells you to use
  `--force`.
- **Never leaves sudoers half-written.** The rule is generated in a temp file, checked
  with `visudo -cf`, and only then installed with mode `0440`. A failed check leaves
  `/etc/sudoers.d/` untouched.
- **Idempotent.** Re-running is safe: backups are timestamped, directories are created
  only if missing.
- **Non-fatal side steps.** A read-only `/var/log` or a missing `visudo` produces a
  warning, not an abort.

#### Verify

```bash
sec-status --version
# sec-status 2.1.1

sudo ./installer.sh status
```

`status` is the fastest way to diagnose the classic *"version mismatch"* problem —
it prints every copy of `sec-status` found in `$PATH`:

```
  In PATH                    : /usr/local/bin/sec-status
  2 copies in PATH — check for stale versions
      /usr/local/bin/sec-status
      /home/user/.local/bin/sec-status
```

### 4.2 Manual install (no installer)

System-wide:

```bash
sudo install -m 0755 -o root -g root sec-status.sh /usr/local/bin/sec-status
```

Per-user (no root needed, but §03/§04/§06/§07 will be mostly empty):

```bash
mkdir -p ~/.local/bin
install -m 0755 sec-status.sh ~/.local/bin/sec-status
grep -q '.local/bin' <<<"$PATH" || echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
```

If you go manual, you also lose the sudoers allow-list. Create it yourself so that
`--watch` never blocks on a password prompt — see §8.3.

### 4.3 Validate before you trust it

Always parse-check a script you pulled from anywhere, before running it:

```bash
bash -n sec-status.sh       # parse only, no execution
shellcheck sec-status.sh    # optional but strongly advised
```

`installer.sh` does the `bash -n` step for you and refuses to install a file that fails it.

### 4.4 Uninstall

```bash
sudo ./installer.sh uninstall          # keeps /var/log/sec-status
sudo ./installer.sh uninstall --force  # removes logs too
```

Manual removal:

```bash
sudo rm -f /usr/local/bin/sec-status /etc/sudoers.d/sec-status
sudo rm -rf /usr/local/share/doc/sec-status
```

Hardening you applied to the system (UFW rules, fail2ban jails, `sysctl` values) is
**not** reverted — that is deliberate.

---

## 5. Quick start

```bash
# One-shot snapshot (full data — needs root)
sudo sec-status

# Continuous monitoring, refresh every 5 s (default)
sudo sec-status --watch

# Slower refresh, no colours — safe to pipe into a file
sec-status --watch --interval 30 --no-color >> ~/sec-status.log
```

Press **Ctrl+C** to stop `--watch`. The script traps `INT`/`TERM` and exits cleanly.

---

## 6. Command-line reference

```
sec-status [OPTIONS]

  --watch              Continuous monitoring loop
  --interval N         Refresh interval in seconds (integer ≥ 1, default 5)
  --no-color           Disable ANSI colours (also auto-disabled when piped)
  --version            Print version and exit
  --help               Print usage and exit
```

### Behaviour notes

| Situation | Behaviour |
|-----------|-----------|
| Output is piped or redirected | Colours auto-disabled (`[[ -t 1 ]]` fails) and the screen is **not** cleared |
| `NO_COLOR=1` in environment | Colours disabled, even on a TTY |
| `--interval 0` or non-numeric | Rejected with an error, exit code 1 |
| Unknown option | Error + help text, exit code 1 |
| Missing mandatory command | Error listing the missing names, exit code 1 |
| `Ctrl+C` during `--watch` | `[SEC-STATUS] Monitoring stopped.`, exit code 0 |

**Exit codes:** `0` success/normal stop · `1` bad argument or missing dependency.

---

## 7. Understanding each section

### §01 System information
Baseline identity. `Load Average` shows 1/5/15-minute averages; compare against your
CPU core count (`nproc`). A load of `4.0` on a 2-core box means oversubscription.

### §02 Resource usage
- **CPU Usage** — sampled over a 0.25 s window from `/proc/stat`. A momentary `0.0%`
  on an idle box is normal; a sustained `>80%` deserves investigation.
- **RAM Usage** — computed as `(MemTotal − MemAvailable) / MemTotal`. This is the
  *honest* number: it counts reclaimable page cache as free, unlike `MemFree`.
- **Swap Usage** — `Disabled` means no swap partition/file exists. On a 4 GB VPS
  that is a deliberate choice; just know that an OOM kill is your safety net instead.
- **Root Disk Usage** — `df` on `/` only. Other mounts are not shown.

### §03 Security services
`active` / `inactive` per unit. **Important:** `apparmor: active` means the *service*
is running — it does **not** prove profiles are enforcing. Cross-check with §07.

### §04 Fail2ban
Per jail: currently failed, total failed, currently banned, total banned, and the
first 5 banned IPs (`MAX_BANNED_IPS`).

Reading it:
- **Total Failed** is cumulative since the jail started — it never resets. A large
  number is not automatically alarming if **Currently Banned** is small.
- **Currently Failed** near `maxretry` means a ban is imminent.
- **Currently Banned** = IPs blocked right now. If this is 0 but Total Banned is high,
  bans are expiring — consider longer `bantime` (see §9.2).
- **Total Banned** growing steadily = you are being scanned. Normal for any public IP.

### §05 Listening sockets
`PROTO / LOCAL ADDRESS / PEER ADDRESS / PROCESS`. Capped at `MAX_SOCKETS` (12).

What to look for:
- A listener on `0.0.0.0:*` or `*:*` that you did not install → investigate immediately.
- A database (`3306`, `5432`, `27017`, `6379`) bound to `*` instead of `127.0.0.1`.
- `users:(("...",pid=...,fd=...))` empty → you are not root; re-run with `sudo`.

### §06 Firewall events
Recent `BLOCK`/`REJECT` entries, newest last. `Log Source` tells you where they came
from: `/var/log/ufw.log`, `systemd journal`, or `/var/log/kern.log`.

`SRC` is the remote attacker, `DST` is your server. A steady stream of `SRC` hits on
one port is a scan; if that port is deliberately closed, this is noise, not an incident.

### §07 AppArmor
- **Enforce Profiles** — actively blocking policy violations. Higher is better.
- **Complain Profiles** — logging only, *not* blocking. Should normally be `0`.
- **Unconfined Processes** — running without a profile. Some are unavoidable
  (kernel threads, early boot); a large number means profiles are not loaded.

### §08 Kernel security
| Line | Good value | Meaning |
|------|-----------|---------|
| Kernel Lockdown | `integrity` or `confidentiality` | Kernel refuses unsigned/module tampering. `none` = off. |
| SELinux | `enforcing` | On Ubuntu this is normally `Not installed` — AppArmor is the LSM instead. |
| ASLR | `full` | `randomize_va_space=2`. `1` = partial, `0` = **disabled, fix this**. |

### §09 Summary
Aggregated verdict plus whether privileged data was available. If
`Privilege Access: limited`, treat §04–§07 as incomplete.

---

## 8. Configuration & tuning

### 8.1 Script-level variables

Edit the block near the top of the file:

```bash
WATCH_MODE=false          # overridden by --watch
REFRESH_INTERVAL=5        # overridden by --interval
COLOR_ENABLED=true        # overridden by --no-color / NO_COLOR / non-TTY
PRIVILEGED=false          # set at runtime

MAX_BANNED_IPS=5          # banned IPs printed per jail
MAX_SOCKETS=12            # listening sockets printed
MAX_FIREWALL_EVENTS=8     # firewall events printed
```

The four `MAX_*` / `REFRESH_INTERVAL` values can also be set at install time without
editing anything by hand:

```bash
sudo ./installer.sh install --tune MAX_SOCKETS=25 --tune MAX_FIREWALL_EVENTS=20
```

Guidance:

| Variable | Small VPS | Busy server | Notes |
|----------|-----------|-------------|-------|
| `MAX_SOCKETS` | 12 | 25–40 | Raise if you run many services; §05 sorts sensitive ports first |
| `MAX_FIREWALL_EVENTS` | 8 | 20 | Each line is one log record; 20 is still readable |
| `MAX_BANNED_IPS` | 5 | 10 | The remainder is summarised as "N more" |
| `REFRESH_INTERVAL` | 5 | 15–30 | Below 5 s adds load without adding information |

> **Note:** `--interval` accepts any integer ≥ 1, but each cycle already spends
> ~0.25 s sampling CPU. Intervals under 2 s are not meaningful.

### 8.2 Environment variables

```bash
NO_COLOR=1 sec-status        # disable colours (standard NO_COLOR convention)
```

### 8.3 Making `sudo` non-interactive for `--watch`

`--watch` must never stop to ask for a password mid-loop. The script calls `sudo -v`
once at startup, which caches credentials for the default 15 minutes. For a longer
session, either refresh the timestamp or grant a narrow NOPASSWD rule:

The installer writes this for you (§4.1) — it resolves the real path of each binary
and validates the file with `visudo -cf` before installing it as `0440 root:root`:

```
# /etc/sudoers.d/sec-status
Cmnd_Alias SEC_STATUS_READ = /usr/bin/fail2ban-client, /usr/bin/aa-status, \
                             /usr/bin/ss, /usr/bin/journalctl, /usr/bin/tail

ALL ALL=(root) NOPASSWD: SEC_STATUS_READ
```

To write it by hand instead:

```bash
sudo visudo -f /etc/sudoers.d/sec-status
```

Then run `sec-status --watch` **without** `sudo` — it will elevate only those calls.
This is safer than running the whole dashboard as root, because the allow-list is
limited to five read-only binaries: no shell, no editor, no arbitrary command.

Skip it with `--no-sudoers` if you prefer to type your password once per session.

---

## 9. Getting the best results — hardening checklist

`sec-status` is only as useful as the data underneath it. If a section shows
`inactive` or `unavailable`, the fix is in the system, not in the script.

### 9.1 Firewall (UFW) — makes §06 meaningful

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw limit 9011/tcp          # your SSH port; 'limit' throttles brute force
sudo ufw logging medium          # REQUIRED — without this, §06 has no data
sudo ufw enable
sudo ufw status verbose
```

`logging low` logs only blocked packets; `medium` adds allowed ones; `high` adds
rate-limit info. **`medium` is the sweet spot** for this tool.

### 9.2 Fail2ban — makes §04 meaningful

Create `/etc/fail2ban/jail.local` (never edit `jail.conf`):

```ini
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5
ignoreip = 127.0.0.1/8 ::1
# escalating bans: 1h → 2h → 4h … capped
bantime.increment = true
bantime.factor    = 2
bantime.maxtime   = 4w

[sshd]
enabled  = true
port     = 9011
mode     = aggressive
maxretry = 3
bantime  = 1d

[ufw-scan]
enabled  = true
# catches repeated blocked connections from the same source
```

Add a recidive jail to punish repeat offenders across all jails:

```ini
[recidive]
enabled  = true
logpath  = /var/log/fail2ban.log
banaction = %(banaction_allports)s
bantime  = 1w
findtime = 1d
maxretry = 3
```

Apply and verify:

```bash
sudo fail2ban-client -t                  # config test
sudo systemctl restart fail2ban
sudo fail2ban-client status              # jail list
sudo fail2ban-client status sshd         # per-jail detail
```

> **Why your `ufw-scan` jail shows 45 currently banned:** that is fail2ban working
> correctly against internet background noise. `bantime.increment` above will make
> repeat scanners disappear for longer each time.

### 9.3 AppArmor — makes §07 meaningful

```bash
sudo apt install -y apparmor apparmor-utils
sudo systemctl enable --now apparmor
sudo aa-enforce /etc/apparmor.d/*        # move all profiles to enforce
sudo aa-status                           # verify: complain should be 0
```

Never enforce a profile you have not tested — use `aa-complain <profile>` first,
watch the logs, then enforce.

### 9.4 Kernel hardening — makes §08 meaningful

**ASLR** — must be `2`:

```bash
# /etc/sysctl.d/99-hardening.conf
kernel.randomize_va_space = 2
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.yama.ptrace_scope = 1
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
```

```bash
sudo sysctl --system
```

**Kernel lockdown** — `none` is the default on Ubuntu. To enable:

```bash
# /etc/default/grub
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash lockdown=integrity"
```

```bash
sudo update-grub && sudo reboot
```

`integrity` blocks unsigned kernel modules and `/dev/mem` writes. **Test on a
non-production box first** — it can break out-of-tree drivers (NVIDIA, VirtualBox,
some VPN clients).

### 9.5 SSH — reduces §04/§06 noise

```bash
# /etc/ssh/sshd_config.d/99-hardening.conf
Port 9011
PermitRootLogin no
PasswordAuthentication no
PubkeyAuthentication yes
MaxAuthTries 3
LoginGraceTime 20
AllowUsers aiwass
```

```bash
sudo sshd -t && sudo systemctl reload ssh
```

Moving off port 22 removes ~95% of automated noise. It is **not** a security control
on its own — it is noise reduction. Keep fail2ban regardless.

---

## 10. Logging and automation

### 10.1 Persist snapshots

```bash
# one file per run, timestamped
sudo sec-status --no-color > "/var/log/sec-status/$(date +%F_%H%M).txt"

# append a rolling history
sudo sec-status --no-color >> /var/log/sec-status/history.log
```

Rotate with `logrotate`:

```
# /etc/logrotate.d/sec-status
/var/log/sec-status/*.log {
    weekly
    rotate 8
    compress
    missingok
    notifempty
}
```

### 10.2 Run on a schedule

```bash
# crontab -e  (root)
*/30 * * * * /usr/local/bin/sec-status --no-color > /var/log/sec-status/$(date +\%F_\%H\%M).txt 2>&1
```

> Escape `%` as `\%` inside crontab, otherwise cron treats it as a newline.

### 10.3 Add alerting yourself

The script has no alerting by design. Compose it with `grep`:

```bash
#!/usr/bin/env bash
# /usr/local/bin/sec-status-alert
out=$(sec-status --no-color 2>/dev/null)

if grep -qE 'Firewall: *: *inactive' <<<"$out"; then
    echo "ALERT: firewall is down on $(hostname)" | mail -s "sec-status" root
fi

if grep -qE 'ASLR: *: *disabled-protection' <<<"$out"; then
    echo "ALERT: ASLR disabled on $(hostname)" | mail -s "sec-status" root
fi
```

Run it from cron every 15 minutes. Because the output format is stable
(`label : value`), `grep` is a reliable integration point.

---

## 11. Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `Missing required commands: ...` | Minimal container / busybox | Install `coreutils`, `gawk`, `sed`, `grep` |
| §04 says "Fail2ban is not installed" | `fail2ban-client` not in `$PATH` | `sudo apt install fail2ban` |
| §04 says "service is not active" | Unit down | `sudo systemctl enable --now fail2ban` |
| §04 says "Unable to retrieve status" | Not root, socket unreadable | Run with `sudo` |
| §05 shows no `PROCESS` column | Not root — `ss -p` hides PIDs | Run with `sudo` |
| §05 shows only one socket | `MAX_SOCKETS` too low, or genuinely idle | Raise the variable; confirm with `ss -lntup` |
| §06 "No recent events" but you know traffic is blocked | UFW logging off, or `ufw.log` absent and journal has no kernel lines | `sudo ufw logging medium`; check `journalctl -k \| grep UFW` |
| §06 source is `systemd journal` on Ubuntu | No `rsyslog`, so no `/var/log/ufw.log` | Normal on 22.04+. Install `rsyslog` if you prefer file logs |
| §07 "aa-status unavailable" | `apparmor-utils` missing | `sudo apt install apparmor-utils` |
| §08 Kernel Lockdown `Interface unavailable` | Kernel built without lockdown, or `/sys/kernel/security` not mounted | `sudo mount -t securityfs securityfs /sys/kernel/security` |
| Colours show as `\033[0;31m` | Terminal lacks ANSI support | Use `--no-color` |
| Screen flickers in `--watch` | `clear` on every cycle | Acceptable; or redirect output to a file |
| `--watch` stops asking for a password | `sudo` timestamp expired (15 min) | See §8.3 NOPASSWD rule |
| Dashboard shows `1.0.0` but source says `2.1.1` | Stale copy earlier in `$PATH` | `sudo ./installer.sh status` lists every copy; remove the old one |
| `installer.sh: bad interpreter` | File not executable, or `/usr/bin/env` blocked | `bash installer.sh ...` or `chmod +x installer.sh` |
| Installer aborts on `/var/log/sec-status` | Read-only or restricted `/var/log` | Non-fatal; re-run with `--no-logdir` |

### Diagnostic one-liners

```bash
sudo ufw status verbose                       # is logging on?
sudo journalctl -k | grep -c UFW              # kernel-level UFW records
sudo fail2ban-client status                   # jail list
sudo fail2ban-client get sshd banip           # current bans
sudo aa-status --enforced                     # count of enforced profiles
cat /proc/sys/kernel/randomize_va_space       # ASLR (want 2)
ss -lntup | sort -k5                          # raw socket list
```

---

## 12. Security notes

- **The script is read-only.** It contains no `iptables`, no `systemctl restart`,
  no file writes. Audit it with `grep -nE 'rm |mv |dd |curl|wget|>[^&]' sec-status`
  before deploying — you will find nothing destructive.
- **Prefer the NOPASSWD allow-list over `sudo sec-status`.** Running the whole
  dashboard as root means every parsing bug runs as root. The allow-list in §8.3
  limits exposure to four read-only binaries.
- **Do not expose the output.** It reveals your kernel version, open ports, and
  banned IPs — a useful reconnaissance summary. Keep it in your terminal or a
  `0600` log file.
- **`--watch` is not a service.** It dies with your SSH session. For persistence
  use `tmux`/`screen`, or the cron approach in §10.2.
- **Verify before you trust.** `bash -n` and `shellcheck` catch most issues; read
  the diff if you update from an untrusted source.

---

## 13. Files installed & removal

Everything the installer touches, in one table:

| Path | Mode | Purpose |
|---|---|---|
| `/usr/local/bin/sec-status` | `0755 root:root` | The tool |
| `/usr/local/bin/sec-status.bak.*` | `0755` | Timestamped backups from upgrades |
| `/usr/local/share/doc/sec-status/README.md` | `0644 root:root` | This document |
| `/etc/sudoers.d/sec-status` | `0440 root:root` | NOPASSWD allow-list for 5 read-only binaries |
| `/var/log/sec-status/` | `0750 root:adm` | Optional log destination (§10) |

No systemd units, no cron jobs, no packages, no config files in `/etc` beyond the
sudoers fragment. Removal is therefore complete and reversible:

```bash
sudo ./installer.sh uninstall          # binary + sudoers + docs, keeps logs
sudo ./installer.sh uninstall --force  # also deletes /var/log/sec-status
```

Hardening applied to the system in §9 (UFW rules, fail2ban jails, `sysctl` values)
is independent of the tool and is **not** reverted by the uninstaller.

---

## License

MIT — see the header of the script. Use it, fork it, ship it.

```
Author: Ata Eskandarifar (sephiroth)
```
