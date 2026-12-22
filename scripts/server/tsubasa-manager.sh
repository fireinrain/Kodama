#!/usr/bin/env bash
# Tsubasa server manager
# Manage tsubasa-server, tsubasa-middle and tsubasa-tun on Linux/systemd.
# Upstream: https://github.com/AFK-in-RL/tsubasa
# License note: Tsubasa is distributed under PolyForm Noncommercial 1.0.0.

set -Eeuo pipefail
IFS=$'\n\t'

readonly REPO="AFK-in-RL/tsubasa"
readonly API_LATEST="https://api.github.com/repos/${REPO}/releases/latest"
readonly RAW_BASE="https://raw.githubusercontent.com/${REPO}/main"
readonly BIN_DIR="/usr/local/bin"
readonly ETC_DIR="/etc/tsubasa"
readonly UNIT_DIR="/etc/systemd/system"
readonly BACKUP_DIR="/var/backups/tsubasa"
readonly LOG_TAG="tsubasa-manager"

VERSION="1.0.0"
EDITOR_BIN="${EDITOR:-vi}"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; CYAN='\033[0;36m'; RESET='\033[0m'

log()  { printf "${GREEN}[+]${RESET} %s\n" "$*"; }
info() { printf "${BLUE}[*]${RESET} %s\n" "$*"; }
warn() { printf "${YELLOW}[!]${RESET} %s\n" "$*" >&2; }
err()  { printf "${RED}[x]${RESET} %s\n" "$*" >&2; }
die()  { err "$*"; exit 1; }

trap 'rc=$?; err "Command failed at line ${LINENO} (exit ${rc})."; exit "$rc"' ERR

usage() {
  cat <<'EOF'
Tsubasa server manager

Usage:
  sudo ./tsubasa-manager.sh menu
  sudo ./tsubasa-manager.sh install <server|middle|tun>
  sudo ./tsubasa-manager.sh update [--no-restart]
  sudo ./tsubasa-manager.sh rollback [--no-restart]
  sudo ./tsubasa-manager.sh start|stop|restart|enable|disable|status [role|all]
  sudo ./tsubasa-manager.sh logs <role> [--follow] [--since 1h]
  sudo ./tsubasa-manager.sh configure <role>
  sudo ./tsubasa-manager.sh edit <role>
  sudo ./tsubasa-manager.sh show-config <role>
  sudo ./tsubasa-manager.sh doctor [role|all]
  sudo ./tsubasa-manager.sh firewall [status|open|close] [role]
  sudo ./tsubasa-manager.sh backup
  sudo ./tsubasa-manager.sh version
  sudo ./tsubasa-manager.sh uninstall <role|all> [--purge]
  sudo ./tsubasa-manager.sh help

Roles:
  server  tsubasa-server: application UDP forwarding relay
  middle  tsubasa-middle: chained relay
  tun     tsubasa-tun: full-IP VPN server / gateway

Notes:
  - Linux + systemd only. Run as root (normally via sudo).
  - install/update download the latest Linux release and verify its SHA256SUMS.
  - TUN gateway mode changes forwarding/NAT while running; Tsubasa reverts these
    changes on a clean SIGTERM shutdown. Keep an independent SSH recovery path.
  - This script does not silently change firewall rules. Use `firewall open`.
EOF
}

need_root() { [[ "${EUID:-$(id -u)}" -eq 0 ]] || die "Run as root: sudo $0 $*"; }
need_linux() { [[ "$(uname -s)" == Linux ]] || die "This manager targets Linux servers only."; }
need_systemd() { command -v systemctl >/dev/null 2>&1 || die "systemd/systemctl not found."; }
need_cmd() { command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"; }

init_dirs() {
  install -d -o root -g root -m 0755 "$ETC_DIR" "$BACKUP_DIR"
}

role_bin() {
  case "$1" in
    server) printf '%s' 'tsubasa-server' ;;
    middle) printf '%s' 'tsubasa-middle' ;;
    tun)    printf '%s' 'tsubasa-tun' ;;
    *) die "Unknown role: $1" ;;
  esac
}
role_unit() { printf 'tsubasa-%s.service' "$1"; }
role_env() { printf '%s/%s.env' "$ETC_DIR" "$1"; }
role_toml() { printf '%s/exit.toml' "$ETC_DIR"; }

valid_role() { [[ "$1" == server || "$1" == middle || "$1" == tun ]]; }

ask() {
  local prompt="$1" default="${2:-}" answer
  if [[ -n "$default" ]]; then
    read -r -p "$prompt [$default]: " answer || true
    printf '%s' "${answer:-$default}"
  else
    read -r -p "$prompt: " answer || true
    printf '%s' "$answer"
  fi
}

ask_secret() {
  local prompt="$1" default="${2:-}" answer
  if [[ -n "$default" ]]; then
    read -r -s -p "$prompt [press Enter to keep current]: " answer || true
    printf '\n' >&2
    printf '%s' "${answer:-$default}"
  else
    read -r -s -p "$prompt: " answer || true
    printf '\n' >&2
    printf '%s' "$answer"
  fi
}

ask_yes_no() {
  local prompt="$1" default="${2:-y}" answer
  if [[ "$default" == y ]]; then
    read -r -p "$prompt [Y/n]: " answer || true
    answer="${answer:-y}"
  else
    read -r -p "$prompt [y/N]: " answer || true
    answer="${answer:-n}"
  fi
  [[ "$answer" =~ ^([Yy]|[Yy][Ee][Ss])$ ]]
}

random_password() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  else
    od -An -N32 -tx1 /dev/urandom | tr -d ' \n'
  fi
}

no_newline_or_space() {
  [[ "$1" != *$'\n'* && "$1" != *$'\r'* && "$1" != *' '* && "$1" != *$'\t'* ]]
}

valid_secret() {
  # Keep EnvironmentFile parsing unambiguous: no whitespace, quotes, comments or shell metacharacters.
  [[ ${#1} -ge 16 && "$1" =~ ^[A-Za-z0-9._~:+/@=-]+$ ]]
}

valid_extra_flags() {
  [[ -z "$1" || "$1" =~ ^[A-Za-z0-9._~:+/@=,-]+([[:space:]]+[A-Za-z0-9._~:+/@=,-]+)*$ ]]
}

valid_toml_token() {
  local re='^([A-Za-z0-9._,:/@+-]|\[|\])+$'
  [[ "$1" =~ $re ]]
}

backup_current_binaries() {
  local stamp dest found=0 bin
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  dest="$BACKUP_DIR/$stamp"
  install -d -o root -g root -m 0700 "$dest"
  for bin in tsubasa-server tsubasa-middle tsubasa-tun tsubasa-client; do
    if [[ -x "$BIN_DIR/$bin" ]]; then
      cp -a "$BIN_DIR/$bin" "$dest/"
      found=1
    fi
  done
  if (( found )); then
    printf 'created=%s\n' "$stamp" > "$dest/manifest"
    chmod 0600 "$dest/manifest"
    log "Binary backup created: $dest"
  else
    rmdir "$dest" 2>/dev/null || true
    info "No existing Tsubasa binaries to back up."
  fi
}

latest_backup_dir() {
  find "$BACKUP_DIR" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort | tail -n1 | sed "s#^#$BACKUP_DIR/#"
}

fetch_release_metadata() {
  need_cmd curl
  need_cmd python3
  local json="$1"
  curl -fsSL --retry 3 --retry-delay 2 \
    -H 'Accept: application/vnd.github+json' \
    -H 'User-Agent: tsubasa-manager' "$API_LATEST" -o "$json"
  python3 - "$json" "$(uname -m)" <<'PY'
import json, re, sys
p, machine = sys.argv[1], sys.argv[2]
with open(p, encoding="utf-8") as f:
    release = json.load(f)
if release.get("draft") or release.get("prerelease"):
    raise SystemExit("Latest GitHub release is not a stable published release")
arch = {"x86_64":"amd64", "amd64":"amd64", "aarch64":"arm64", "arm64":"arm64"}.get(machine)
if not arch:
    raise SystemExit(f"Unsupported CPU architecture: {machine}")
assets = release.get("assets", [])
archives = []
checksums = []
for a in assets:
    name = a.get("name", "")
    low = name.lower()
    if "sha256sums" in low or ("sha256" in low and (low.endswith(".txt") or low.endswith(".sum"))):
        checksums.append(a)
    if "linux" in low and arch in low and re.search(r"\.(tar\.gz|tgz|tar\.xz|zip)$", low):
        archives.append(a)
if not archives:
    raise SystemExit(f"No Linux {arch} archive found in release assets")
# Prefer the most explicit platform-specific release artifact.
archives.sort(key=lambda a: ("linux-" + arch in a.get("name", "").lower(), a.get("name", "")), reverse=True)
if not checksums:
    raise SystemExit("Release has no SHA256SUMS asset; refusing an unverifiable install")
checksums.sort(key=lambda a: (release.get("tag_name", "") in a.get("name", ""), a.get("name", "")), reverse=True)
a, c = archives[0], checksums[0]
print(release.get("tag_name", ""))
print(a["name"])
print(a["browser_download_url"])
print(c["name"])
print(c["browser_download_url"])
PY
}

install_from_latest_release() {
  local tmp meta tag archive_name archive_url sum_name sum_url archive_path sum_path extract_dir
  need_cmd curl; need_cmd python3; need_cmd tar; need_cmd sha256sum
  tmp="$(mktemp -d)"
  trap 'rm -rf "${tmp:-}"' RETURN
  meta="$tmp/release.json"
  mapfile -t data < <(fetch_release_metadata "$meta")
  ((${#data[@]} == 5)) || die "Could not determine latest release assets."
  tag="${data[0]}"; archive_name="${data[1]}"; archive_url="${data[2]}"; sum_name="${data[3]}"; sum_url="${data[4]}"
  [[ -n "$tag" ]] || die "GitHub returned an empty release tag."
  log "Downloading Tsubasa ${tag} (${archive_name})..."
  archive_path="$tmp/$archive_name"
  sum_path="$tmp/$sum_name"
  curl -fL --retry 3 --retry-delay 2 "$archive_url" -o "$archive_path"
  curl -fL --retry 3 --retry-delay 2 "$sum_url" -o "$sum_path"
  if ! grep -Fq "$archive_name" "$sum_path"; then
    die "Checksum manifest does not contain $archive_name; refusing installation."
  fi
  (cd "$tmp" && sha256sum -c --ignore-missing "$sum_name") || die "SHA256 verification failed."
  extract_dir="$tmp/extracted"
  mkdir -p "$extract_dir"
  case "$archive_name" in
    *.zip) need_cmd unzip; unzip -q "$archive_path" -d "$extract_dir" ;;
    *.tar.gz|*.tgz|*.tar.xz) tar -xf "$archive_path" -C "$extract_dir" ;;
    *) die "Unsupported archive format: $archive_name" ;;
  esac
  local bin
  for bin in tsubasa-server tsubasa-middle tsubasa-tun tsubasa-client; do
    local found
    found="$(find "$extract_dir" -type f -name "$bin" -print -quit)"
    if [[ -n "$found" ]]; then
      install -o root -g root -m 0755 "$found" "$BIN_DIR/$bin"
    fi
  done
  [[ -x "$BIN_DIR/tsubasa-server" || -x "$BIN_DIR/tsubasa-middle" || -x "$BIN_DIR/tsubasa-tun" ]] || die "Archive did not contain expected Tsubasa binaries."
  log "Installed Tsubasa release ${tag}."
  printf '%s\n' "$tag" > "$ETC_DIR/installed-release"
  chmod 0644 "$ETC_DIR/installed-release"
}

systemd_type() {
  local ver major
  ver="$(systemctl --version 2>/dev/null | awk 'NR==1 {print $2}')"
  major="${ver%%.*}"
  if [[ "$major" =~ ^[0-9]+$ ]] && (( major >= 240 )); then printf 'exec'; else printf 'simple'; fi
}

write_unit() {
  local role="$1" unit type
  unit="$(role_unit "$role")"
  type="$(systemd_type)"
  case "$role" in
    server)
      cat > "$UNIT_DIR/$unit" <<EOF
[Unit]
Description=tsubasa server (UDP size-window-dodging transport)
Documentation=https://github.com/AFK-in-RL/tsubasa
After=network-online.target
Wants=network-online.target

[Service]
Type=$type
EnvironmentFile=$ETC_DIR/server.env
ExecStart=$BIN_DIR/tsubasa-server \$TSUBASA_FLAGS
Restart=on-failure
RestartSec=5s
KillSignal=SIGTERM
TimeoutStopSec=15s
LimitNOFILE=1048576
DynamicUser=yes
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_INET AF_INET6
RestrictNamespaces=yes
RestrictSUIDSGID=yes
LockPersonality=yes
MemoryDenyWriteExecute=yes
SystemCallFilter=@system-service
SystemCallErrorNumber=EPERM

[Install]
WantedBy=multi-user.target
EOF
      ;;
    middle)
      cat > "$UNIT_DIR/$unit" <<EOF
[Unit]
Description=tsubasa middle relay (chained transport)
Documentation=https://github.com/AFK-in-RL/tsubasa
After=network-online.target
Wants=network-online.target

[Service]
Type=$type
EnvironmentFile=$ETC_DIR/middle.env
ExecStart=$BIN_DIR/tsubasa-middle \$TSUBASA_FLAGS
Restart=on-failure
RestartSec=5s
KillSignal=SIGTERM
TimeoutStopSec=15s
LimitNOFILE=1048576
DynamicUser=yes
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_INET AF_INET6
RestrictNamespaces=yes
RestrictSUIDSGID=yes
LockPersonality=yes
MemoryDenyWriteExecute=yes
SystemCallFilter=@system-service
SystemCallErrorNumber=EPERM

[Install]
WantedBy=multi-user.target
EOF
      ;;
    tun)
      cat > "$UNIT_DIR/$unit" <<EOF
[Unit]
Description=tsubasa TUN VPN (full-IP over size-window-dodging transport)
Documentation=https://github.com/AFK-in-RL/tsubasa
After=network-online.target
Wants=network-online.target

[Service]
Type=$type
EnvironmentFile=$ETC_DIR/tun.env
ExecStart=$BIN_DIR/tsubasa-tun \$TSUBASA_FLAGS
Restart=on-failure
RestartSec=5s
KillSignal=SIGTERM
TimeoutStopSec=20s
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_RAW
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_RAW
DeviceAllow=/dev/net/tun rw
NoNewPrivileges=yes
ProtectHome=yes
ProtectControlGroups=yes
RestrictNamespaces=yes
LockPersonality=yes

[Install]
WantedBy=multi-user.target
EOF
      ;;
  esac
  chmod 0644 "$UNIT_DIR/$unit"
  log "Installed systemd unit: $unit"
}

configure_server() {
  local listen upstream password workers fec obfs extras flags env
  env="$(role_env server)"
  listen="$(ask 'Listen address (UDP port; e.g. :15300 or :15300-15307)' ':15300')"
  upstream="$(ask 'Upstream application address (e.g. 127.0.0.1:51820)' '127.0.0.1:51820')"
  workers="$(ask 'SO_REUSEPORT workers' '2')"
  [[ "$workers" =~ ^[1-9][0-9]*$ ]] || die "Workers must be a positive integer."
  valid_toml_token "$listen" && valid_toml_token "$upstream" || die "Listen/upstream contains unsupported characters."
  password="$(ask_secret 'Pre-shared password (empty is not allowed)' "$(random_password)")"
  valid_secret "$password" || die "Password cannot be empty."
  fec=false; obfs=false
  ask_yes_no 'Enable forward error correction (-fec)?' y && fec=true
  ask_yes_no 'Enable obfuscation (-obfs)?' y && obfs=true
  extras="$(ask 'Extra CLI flags (optional; leave empty for defaults)' '')"
  valid_extra_flags "$extras" || die "Extra flags contain characters unsafe for systemd EnvironmentFile."
  if [[ " $extras " == *" -cc "* ]]; then
    warn "Upstream release 300.07 documents a serious experimental -cc pacing issue; leave -cc disabled unless you have tested a fixed release."
  fi
  flags="-listen $listen -upstream $upstream -workers $workers"
  [[ "$fec" == true ]] && flags+=" -fec"
  [[ "$obfs" == true ]] && flags+=" -obfs"
  [[ -n "$extras" ]] && flags+=" $extras"
  cat > "$env" <<EOF
# Managed by tsubasa-manager. Keep this file root-only.
TSUBASA_PASSWORD=$password
TSUBASA_FLAGS=$flags
EOF
  chown root:root "$env"; chmod 0600 "$env"
  log "Wrote $env (password redacted by show-config)."
}

configure_middle() {
  local listen next password up_password fec obfs extras flags env
  env="$(role_env middle)"
  listen="$(ask 'Listen address (e.g. :15300)' ':15300')"
  next="$(ask 'Next-hop Tsubasa address (host:port)' 'landing.example.net:15300')"
  valid_toml_token "$listen" && valid_toml_token "$next" || die "Listen/next-hop contains unsupported characters."
  password="$(ask_secret 'Downstream PSK' "$(random_password)")"
  valid_secret "$password" || die "Password cannot be empty."
  up_password="$(ask_secret 'Upstream PSK (Enter to use the downstream PSK)' "$password")"
  fec=false; obfs=false
  ask_yes_no 'Enable forward error correction (-fec)?' y && fec=true
  ask_yes_no 'Enable obfuscation (-obfs)?' y && obfs=true
  extras="$(ask 'Extra CLI flags (optional)' '')"
  valid_extra_flags "$extras" || die "Extra flags contain characters unsafe for systemd EnvironmentFile."
  if [[ " $extras " == *" -cc "* ]]; then
    warn "Upstream release 300.07 documents a serious experimental -cc pacing issue; leave -cc disabled unless you have tested a fixed release."
  fi
  flags="-listen $listen -next $next"
  [[ "$fec" == true ]] && flags+=" -fec"
  [[ "$obfs" == true ]] && flags+=" -obfs"
  [[ -n "$extras" ]] && flags+=" $extras"
  {
    printf '# Managed by tsubasa-manager. Keep this file root-only.\n'
    printf 'TSUBASA_PASSWORD=%s\n' "$password"
    [[ "$up_password" != "$password" ]] && printf 'TSUBASA_UP_PASSWORD=%s\n' "$up_password"
    printf 'TSUBASA_FLAGS=%s\n' "$flags"
  } > "$env"
  chown root:root "$env"; chmod 0600 "$env"
  log "Wrote $env."
}

configure_tun() {
  local listen tun_addr gateway fec obfs streams multi c2c max_rate metrics peers password env toml
  env="$(role_env tun)"; toml="$(role_toml)"
  listen="$(ask 'Listen address (e.g. :15300 or :15300-15307)' ':15300')"
  tun_addr="$(ask 'Server TUN address/prefix' '10.9.0.1/24')"
  valid_toml_token "$listen" && valid_toml_token "$tun_addr" || die "Listen/TUN address contains unsupported TOML characters."
  gateway=false; fec=false; obfs=false; streams=false; multi=false; c2c=false
  ask_yes_no 'Enable gateway mode (forward client traffic to the Internet)?' y && gateway=true
  ask_yes_no 'Enable FEC?' y && fec=true
  ask_yes_no 'Enable obfuscation?' y && obfs=true
  ask_yes_no 'Enable TCP streams (-streams)?' y && streams=true
  ask_yes_no 'Enable multi-client mode?' n && multi=true
  if [[ "$multi" == true ]]; then
    ask_yes_no 'Allow clients to reach each other (-client-to-client)?' n && c2c=true
  fi
  max_rate="$(ask 'Maximum advertised uplink rate (optional, e.g. 100M)' '')"
  [[ -z "$max_rate" || "$max_rate" =~ ^[A-Za-z0-9.]+$ ]] || die "max-rate must be a simple value such as 100M."
  metrics="$(ask 'Metrics listener (blank disables; recommend 127.0.0.1:9300)' '127.0.0.1:9300')"
  [[ -z "$metrics" ]] || valid_toml_token "$metrics" || die "Metrics listener contains unsupported characters."
  peers=""
  if [[ "$multi" == true ]] && ask_yes_no 'Use a per-client peers.toml file?' y; then
    peers="$ETC_DIR/peers.toml"
    if [[ ! -e "$peers" ]]; then
      cat > "$peers" <<'EOF'
# One section per client. Use a unique long password and unique tunnel IP per client.
# [laptop]
# password = "replace-with-a-long-random-secret"
# ips = ["10.9.0.2"]
EOF
      chown root:root "$peers"; chmod 0600 "$peers"
      warn "Created template $peers. Edit it and add clients before connecting them."
    fi
  fi
  password="$(ask_secret 'Shared PSK (can remain unused if peers.toml defines every client)' "$(random_password)")"
  valid_secret "$password" || die "Password cannot be empty. For peers-only mode use a random placeholder."
  {
    printf '# Generated by tsubasa-manager. CLI flags override this file.\n'
    printf 'mode = "server"\n'
    printf 'listen = "%s"\n' "$listen"
    printf 'tun-addr = "%s"\n' "$tun_addr"
    printf 'gateway = %s\n' "$gateway"
    printf 'fec = %s\n' "$fec"
    printf 'obfs = %s\n' "$obfs"
    printf 'streams = %s\n' "$streams"
    [[ "$multi" == true ]] && printf 'multi = true\n'
    [[ "$c2c" == true ]] && printf 'client-to-client = true\n'
    [[ -n "$peers" ]] && printf 'peers = "%s"\n' "$peers"
    [[ -n "$max_rate" ]] && printf 'max-rate = "%s"\n' "$max_rate"
    [[ -n "$metrics" ]] && printf 'metrics = "%s"\n' "$metrics"
  } > "$toml"
  printf '# Managed by tsubasa-manager. Password is kept outside the TOML.\nTSUBASA_PASSWORD=%s\nTSUBASA_FLAGS=-config %s\n' "$password" "$toml" > "$env"
  chown root:root "$toml" "$env"; chmod 0600 "$toml" "$env"
  log "Wrote $toml and $env."
  if [[ "$gateway" == true ]]; then
    warn "Gateway mode changes IP forwarding and NAT while running. Verify your SSH route and firewall before starting."
  fi
}

configure_role() {
  local role="$1"
  valid_role "$role" || die "Unknown role: $role"
  init_dirs
  case "$role" in
    server) configure_server ;;
    middle) configure_middle ;;
    tun) configure_tun ;;
  esac
  write_unit "$role"
  systemctl daemon-reload
  log "Configuration completed for $role."
  if ask_yes_no "Enable $role at boot?" y; then systemctl enable "$(role_unit "$role")"; fi
  if ask_yes_no "Start/restart $role now?" y; then systemctl restart "$(role_unit "$role")" 2>/dev/null || systemctl start "$(role_unit "$role")"; fi
}

install_role() {
  local role="$1"
  valid_role "$role" || die "Usage: $0 install <server|middle|tun>"
  need_root; need_linux; need_systemd
  need_cmd curl; need_cmd python3; need_cmd sha256sum
  init_dirs
  if [[ ! -x "$BIN_DIR/$(role_bin "$role")" ]]; then
    install_from_latest_release
  else
    if ask_yes_no 'Tsubasa binaries already exist. Download latest release now?' y; then
      backup_current_binaries
      install_from_latest_release
    fi
  fi
  if [[ -e "$(role_env "$role")" ]]; then
    if ask_yes_no "Existing configuration $(role_env "$role") found. Reconfigure it?" n; then
      configure_role "$role"
    else
      write_unit "$role"
      systemctl daemon-reload
      if ask_yes_no "Enable and start $role?" y; then
        systemctl enable --now "$(role_unit "$role")"
      fi
    fi
  else
    configure_role "$role"
  fi
  log "Install flow completed for $role."
}

service_action() {
  local action="$1" target="${2:-all}" role unit
  need_root; need_systemd
  if [[ "$target" == all ]]; then
    for role in server middle tun; do
      unit="$(role_unit "$role")"
      [[ -f "$UNIT_DIR/$unit" ]] || continue
      case "$action" in
        start) systemctl start "$unit" ;;
        stop) systemctl stop "$unit" ;;
        restart) systemctl restart "$unit" ;;
        enable) systemctl enable "$unit" ;;
        disable) systemctl disable "$unit" ;;
      esac
    done
  else
    valid_role "$target" || die "Unknown role: $target"
    unit="$(role_unit "$target")"
    [[ -f "$UNIT_DIR/$unit" ]] || die "$unit is not installed."
    case "$action" in
      start) systemctl start "$unit" ;;
      stop) systemctl stop "$unit" ;;
      restart) systemctl restart "$unit" ;;
      enable) systemctl enable "$unit" ;;
      disable) systemctl disable "$unit" ;;
    esac
  fi
  log "$action completed for $target."
}

show_status() {
  need_systemd
  local target="${1:-all}" role unit
  for role in server middle tun; do
    [[ "$target" == all || "$target" == "$role" ]] || continue
    unit="$(role_unit "$role")"
    [[ -f "$UNIT_DIR/$unit" ]] || continue
    printf '\n%s\n' "===== $unit ====="
    systemctl status --no-pager --full "$unit" || true
  done
}

show_logs() {
  local role="$1" follow="" since=""
  shift || true
  valid_role "$role" || die "Usage: $0 logs <server|middle|tun> [--follow] [--since 1h]"
  while (($#)); do
    case "$1" in
      --follow|-f) follow='-f'; shift ;;
      --since) (($# >= 2)) || die "--since requires a value"; since="$2"; shift 2 ;;
      *) die "Unknown logs option: $1" ;;
    esac
  done
  need_cmd journalctl
  local args=(-u "$(role_unit "$role")" --no-pager -n 200)
  [[ -n "$since" ]] && args+=(--since "$since")
  [[ -n "$follow" ]] && args+=(-f)
  journalctl "${args[@]}"
}

show_config() {
  local role="$1" file
  valid_role "$role" || die "Unknown role: $role"
  file="$(role_env "$role")"
  [[ -f "$file" ]] || die "Configuration not found: $file"
  printf '%s\n' "===== $file (secrets redacted) ====="
  sed -E 's/^(TSUBASA_PASSWORD|TSUBASA_UP_PASSWORD)=.*/\1=********/; s/^password[[:space:]]*=.*/password = "********"/' "$file"
  if [[ "$role" == tun && -f "$(role_toml)" ]]; then
    printf '\n%s\n' "===== $(role_toml) ====="
    sed -E 's/^password[[:space:]]*=.*/password = "********"/' "$(role_toml)"
  fi
  if [[ "$role" == tun && -f "$ETC_DIR/peers.toml" ]]; then
    printf '\n%s\n' "===== $ETC_DIR/peers.toml (passwords redacted) ====="
    sed -E 's/^password[[:space:]]*=.*/password = "********"/' "$ETC_DIR/peers.toml"
  fi
}

edit_config() {
  need_root
  local role="$1" file
  valid_role "$role" || die "Unknown role: $role"
  need_root
  file="$(role_env "$role")"
  [[ -f "$file" ]] || die "Configuration not found: $file"
  "$EDITOR_BIN" "$file"
  chmod 0600 "$file"; chown root:root "$file"
  if [[ "$role" == tun && -f "$(role_toml)" ]]; then
    if ask_yes_no 'Edit exit.toml too?' y; then "$EDITOR_BIN" "$(role_toml)"; chmod 0600 "$(role_toml)"; fi
    if [[ -f "$ETC_DIR/peers.toml" ]] && ask_yes_no 'Edit peers.toml too?' n; then "$EDITOR_BIN" "$ETC_DIR/peers.toml"; chmod 0600 "$ETC_DIR/peers.toml"; fi
  fi
  log 'Configuration edited. Run restart to apply changes; Tsubasa does not hot-reload configuration.'
}

version_info() {
  local bin
  for bin in tsubasa-server tsubasa-middle tsubasa-tun tsubasa-client; do
    if [[ -x "$BIN_DIR/$bin" ]]; then
      printf '%-18s ' "$bin"
      "$BIN_DIR/$bin" -version 2>&1 || true
    fi
  done
  [[ -f "$ETC_DIR/installed-release" ]] && printf 'release marker: %s\n' "$(cat "$ETC_DIR/installed-release")"
}

restart_active_services() {
  local role unit
  for role in server middle tun; do
    unit="$(role_unit "$role")"
    if [[ -f "$UNIT_DIR/$unit" ]] && systemctl is-active --quiet "$unit"; then
      systemctl restart "$unit"
      log "Restarted $unit"
    fi
  done
}

update_release() {
  need_root; need_linux; need_systemd
  init_dirs
  backup_current_binaries
  install_from_latest_release
  systemctl daemon-reload
  if [[ "${1:-}" != --no-restart ]]; then restart_active_services; fi
  log 'Update completed.'
}

rollback_release() {
  need_root; need_linux; need_systemd
  local dir bin count=0
  dir="$(latest_backup_dir)"
  [[ -n "$dir" && -d "$dir" ]] || die "No binary backup found in $BACKUP_DIR"
  for bin in tsubasa-server tsubasa-middle tsubasa-tun tsubasa-client; do
    if [[ -f "$dir/$bin" ]]; then
      install -o root -g root -m 0755 "$dir/$bin" "$BIN_DIR/$bin"
      ((count+=1))
    fi
  done
  (( count > 0 )) || die "Backup directory contains no Tsubasa binaries: $dir"
  systemctl daemon-reload
  if [[ "${1:-}" != --no-restart ]]; then restart_active_services; fi
  log "Rollback completed from $dir"
}

backup_configs() {
  need_root
  init_dirs
  local stamp dest
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  dest="$BACKUP_DIR/config-$stamp.tar.gz"
  if [[ -d "$ETC_DIR" ]]; then
    tar -czf "$dest" -C /etc tsubasa
    chmod 0600 "$dest"
    log "Configuration backup created: $dest"
  else
    warn 'No configuration directory to back up.'
  fi
}

parse_listen_port() {
  local role="$1" value=""
  case "$role" in
    server|middle)
      value="$(sed -nE 's/^TSUBASA_FLAGS=.*-listen[[:space:]]+([^[:space:]]+).*/\1/p' "$(role_env "$role")" | head -n1)"
      ;;
    tun)
      value="$(sed -nE 's/^[[:space:]]*listen[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$(role_toml)")"
      ;;
  esac
  value="${value##*:}"
  printf '%s' "$value"
}

firewall_status() {
  info 'Firewall tools detected:'
  if command -v ufw >/dev/null 2>&1; then ufw status verbose || true; fi
  if command -v firewall-cmd >/dev/null 2>&1; then firewall-cmd --state 2>/dev/null || true; firewall-cmd --list-ports 2>/dev/null || true; fi
  if command -v nft >/dev/null 2>&1; then nft list ruleset 2>/dev/null | head -n 80 || true; fi
  if command -v iptables >/dev/null 2>&1; then iptables -S 2>/dev/null | head -n 50 || true; fi
}

firewall_change() {
  local action="$1" role="$2" port proto
  valid_role "$role" || die "Unknown role: $role"
  [[ -f "$(role_env "$role")" ]] || die "$role is not configured."
  port="$(parse_listen_port "$role")"
  [[ -n "$port" ]] || die "Could not parse listen port. Inspect configuration manually."
  [[ "$port" =~ ^[0-9]+(-[0-9]+)?$ ]] || die "Parsed listen value is not a port/range: $port"
  if command -v ufw >/dev/null 2>&1; then
    if [[ "$action" == open ]]; then ufw allow "$port/udp" comment "tsubasa-$role"; else ufw delete allow "$port/udp" || true; fi
    if [[ "$role" == tun ]] && ask_yes_no 'Also allow TCP on this port (for TCP/TLS transport where used)?' y; then
      if [[ "$action" == open ]]; then ufw allow "$port/tcp" comment "tsubasa-$role"; else ufw delete allow "$port/tcp" || true; fi
    fi
  elif command -v firewall-cmd >/dev/null 2>&1; then
    if [[ "$action" == open ]]; then
      firewall-cmd --permanent --add-port="$port/udp"
    else
      firewall-cmd --permanent --remove-port="$port/udp" || true
    fi
    if [[ "$role" == tun ]] && ask_yes_no 'Also allow TCP on this port (for TCP/TLS transport where used)?' y; then
      if [[ "$action" == open ]]; then firewall-cmd --permanent --add-port="$port/tcp"; else firewall-cmd --permanent --remove-port="$port/tcp" || true; fi
    fi
    firewall-cmd --reload
  else
    die 'Neither ufw nor firewalld is installed. Manage nftables/iptables manually; no firewall changes were made.'
  fi
  log "Firewall $action completed for $role on port $port."
}

doctor_role() {
  local role="$1" bin unit env
  bin="$(role_bin "$role")"; unit="$(role_unit "$role")"; env="$(role_env "$role")"
  printf '\n%s\n' "===== Doctor: $role ====="
  if [[ -x "$BIN_DIR/$bin" ]]; then log "Binary exists: $BIN_DIR/$bin"; else warn "Missing binary: $BIN_DIR/$bin"; fi
  if [[ -f "$UNIT_DIR/$unit" ]]; then log "Unit exists: $UNIT_DIR/$unit"; else warn "Missing unit: $UNIT_DIR/$unit"; fi
  if [[ -f "$env" ]]; then
    log "Environment file exists: $env"
    local mode
    mode="$(stat -c '%a' "$env" 2>/dev/null || stat -f '%Lp' "$env" 2>/dev/null || echo unknown)"
    [[ "$mode" == 600 ]] && log 'Environment file mode is 600.' || warn "Environment file mode is $mode (recommended 600)."
  else
    warn "Missing environment file: $env"
  fi
  if systemctl is-active --quiet "$unit"; then log 'Service is active.'; else warn 'Service is not active.'; fi
  if [[ "$role" == tun ]]; then
    [[ -c /dev/net/tun ]] && log '/dev/net/tun exists.' || warn '/dev/net/tun is missing; TUN mode cannot start.'
    [[ -f "$(role_toml)" ]] && log 'exit.toml exists.' || warn 'exit.toml is missing.'
    if grep -qE '^[[:space:]]*gateway[[:space:]]*=[[:space:]]*true' "$(role_toml)" 2>/dev/null; then
      info 'Gateway mode is enabled; verify upstream route, forwarding and NAT.'
      command -v ip >/dev/null 2>&1 && ip route show default || true
      command -v sysctl >/dev/null 2>&1 && sysctl net.ipv4.ip_forward 2>/dev/null || true
    fi
  fi
  if command -v ss >/dev/null 2>&1; then
    info 'Relevant listening sockets (may require root to show process names):'
    ss -lntup 2>/dev/null | grep -E 'tsubasa|:15300|:1530[0-9]' || true
  fi
}

doctor() {
  need_root; need_linux; need_systemd
  local target="${1:-all}" role
  info "OS: $(. /etc/os-release 2>/dev/null; printf '%s %s' "${PRETTY_NAME:-Linux}" "${VERSION_ID:-}")"
  info "Kernel: $(uname -r) / $(uname -m)"
  info "systemd: $(systemctl --version | head -n1)"
  for role in server middle tun; do
    [[ "$target" == all || "$target" == "$role" ]] || continue
    [[ -f "$(UNIT_DIR)/$(role_unit "$role")" || -e "$(role_env "$role")" || -x "$BIN_DIR/$(role_bin "$role")" ]] || continue
    doctor_role "$role"
  done
  info 'Firewall status:'
  firewall_status
}

uninstall_role() {
  local role="$1" purge="${2:-}" unit
  valid_role "$role" || die "Unknown role: $role"
  need_root; need_systemd
  unit="$(role_unit "$role")"
  systemctl disable --now "$unit" 2>/dev/null || true
  rm -f "$UNIT_DIR/$unit"
  systemctl daemon-reload
  systemctl reset-failed "$unit" 2>/dev/null || true
  if [[ "$purge" == --purge ]]; then
    rm -f "$(role_env "$role")"
    if [[ "$role" == tun ]]; then rm -f "$(role_toml)" "$ETC_DIR/peers.toml"; fi
  fi
  if [[ "$purge" != --purge ]]; then
    warn "Configuration preserved under $ETC_DIR. Use --purge to remove it."
  fi
  if [[ "$role" == tun && "$purge" == --purge ]]; then
    warn 'Review the host routing table and firewall after uninstall, especially if the service was killed uncleanly.'
  fi
  log "Uninstalled service role: $role"
}

uninstall_all() {
  local purge="${1:-}" role
  for role in server middle tun; do
    [[ -f "$UNIT_DIR/$(role_unit "$role")" ]] && uninstall_role "$role" "$purge" || true
  done
  if [[ "$purge" == --purge ]]; then
    rm -f "$BIN_DIR/tsubasa-server" "$BIN_DIR/tsubasa-middle" "$BIN_DIR/tsubasa-tun" "$BIN_DIR/tsubasa-client"
    rm -rf "$ETC_DIR"
    log 'All Tsubasa services, binaries and configuration removed. Backups were retained.'
  else
    warn 'Services removed; binaries and configuration preserved. Run uninstall all --purge to remove them.'
  fi
}

install_dependencies_hint() {
  info 'Required runtime tools: systemd, curl, python3, tar, sha256sum, ss (iproute2).'
  info 'Debian/Ubuntu: apt-get update && apt-get install -y curl python3 tar coreutils iproute2'
  info 'RHEL/Rocky/Alma: dnf install -y curl python3 tar coreutils iproute'
}

menu() {
  need_root; need_linux; need_systemd
  while true; do
    printf '\n%bTsubasa Server Manager v%s%b\n' "$CYAN" "$VERSION" "$RESET"
    cat <<'EOF'
  1) Install/configure tsubasa-server
  2) Install/configure tsubasa-middle
  3) Install/configure tsubasa-tun (VPN gateway)
  4) Service status
  5) Start service
  6) Stop service
  7) Restart service
  8) View logs
  9) Edit configuration
 10) Show configuration (secrets redacted)
 11) Update to latest release
 12) Roll back binaries
 13) Run diagnostics
 14) Firewall status / open port
 15) Backup configuration
 16) Show installed versions
 17) Uninstall service
  0) Exit
EOF
    local choice role
    read -r -p 'Select: ' choice || return 0
    case "$choice" in
      1) install_role server ;;
      2) install_role middle ;;
      3) install_role tun ;;
      4) show_status all ;;
      5|6|7)
        role="$(ask 'Role (server/middle/tun/all)' all)"
        case "$choice" in 5) service_action start "$role";; 6) service_action stop "$role";; 7) service_action restart "$role";; esac
        ;;
      8) role="$(ask 'Role (server/middle/tun)')"; show_logs "$role" --follow ;;
      9) role="$(ask 'Role (server/middle/tun)')"; edit_config "$role" ;;
      10) role="$(ask 'Role (server/middle/tun)')"; show_config "$role" ;;
      11) update_release ;;
      12) rollback_release ;;
      13) doctor all ;;
      14)
        firewall_status
        if ask_yes_no 'Open a Tsubasa role port now?' n; then
          role="$(ask 'Role (server/middle/tun)')"
          firewall_change open "$role"
        fi
        ;;
      15) backup_configs ;;
      16) version_info ;;
      17)
        role="$(ask 'Role (server/middle/tun/all)')"
        if ask_yes_no 'Permanently remove configuration too?' n; then
          [[ "$role" == all ]] && uninstall_all --purge || uninstall_role "$role" --purge
        else
          [[ "$role" == all ]] && uninstall_all || uninstall_role "$role"
        fi
        ;;
      0) return 0 ;;
      *) warn 'Unknown selection.' ;;
    esac
  done
}

main() {
  local cmd="${1:-menu}"
  case "$cmd" in
    menu) shift || true; menu ;;
    install) shift; (($# >= 1)) || die 'Usage: install <server|middle|tun>'; install_role "$1" ;;
    update) shift || true; update_release "${1:-}" ;;
    rollback) shift || true; rollback_release "${1:-}" ;;
    start|stop|restart|enable|disable) shift || true; service_action "$cmd" "${1:-all}" ;;
    status) shift || true; show_status "${1:-all}" ;;
    logs) shift; (($# >= 1)) || die 'Usage: logs <role> [--follow] [--since 1h]'; show_logs "$@" ;;
    configure) shift; (($# >= 1)) || die 'Usage: configure <role>'; need_root; need_systemd; configure_role "$1" ;;
    edit) shift; (($# >= 1)) || die 'Usage: edit <role>'; edit_config "$1" ;;
    show-config) shift; (($# >= 1)) || die 'Usage: show-config <role>'; show_config "$1" ;;
    doctor) shift || true; doctor "${1:-all}" ;;
    firewall)
      shift || true
      local action="${1:-status}" role="${2:-}"
      case "$action" in
        status) firewall_status ;;
        open|close) [[ -n "$role" ]] || die "Usage: firewall $action <role>"; need_root; firewall_change "$action" "$role" ;;
        *) die 'Usage: firewall [status|open|close] [role]' ;;
      esac
      ;;
    backup) backup_configs ;;
    version) version_info ;;
    uninstall)
      shift; (($# >= 1)) || die 'Usage: uninstall <role|all> [--purge]'
      if [[ "$1" == all ]]; then uninstall_all "${2:-}"; else uninstall_role "$1" "${2:-}"; fi
      ;;
    help|-h|--help) usage ;;
    *) usage; die "Unknown command: $cmd" ;;
  esac
}

main "$@"
