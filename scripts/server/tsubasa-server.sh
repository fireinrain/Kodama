#!/usr/bin/env bash
set -euo pipefail

# One-key manager for the tsubasa side of Kodama on a Linux VPS.
#
# Two modes:
#   exit  (default) tsubasa-tun -mode server: a VPN exit for yamabiko/Kodama
#                   clients (TUN + gateway + NAT). Needs root.
#   relay           tsubasa-server: carries one application's UDP to an
#                   upstream (e.g. WireGuard). Clients are NOT yamabiko.
#
# Usage (on the server, as root):
#   sudo ./tsubasa-server.sh install --mode exit --listen :15300 --tun-addr 10.9.0.1/24
#   sudo ./tsubasa-server.sh install --mode relay --upstream 127.0.0.1:51820
#   sudo ./tsubasa-server.sh start|stop|restart|status|logs|config|uninstall
#
# Options for install:
#   --mode exit|relay        default: exit
#   --listen ADDR            default: :15300
#   --tun-addr CIDR          exit mode only, default: 10.9.0.1/24
#   --upstream HOST:PORT     relay mode only (required for relay)
#   --bin PATH               tsubasa binary (default: auto-detect in PATH)
#   --password SECRET        TSUBASA_PASSWORD (else reads $TSUBASA_PASSWORD,
#                            keeps the existing one, or asks interactively)
#   --obfs / --no-obfs       default: --obfs
#   --streams / --no-streams exit mode only, default: --streams
#   --fec / --no-fec         default: --fec
#   --workers N              relay mode only, default: 2

SERVICE_NAME="tsubasa-exit"
UNIT_PATH="/etc/systemd/system/${SERVICE_NAME}.service"
ENV_DIR="/etc/tsubasa"
ENV_PATH="$ENV_DIR/server.env"

die()  { echo "error: $*" >&2; exit 1; }
note() { echo "==> $*"; }

require_root() {
  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    die "run as root: sudo $0 $*"
  fi
}

require_systemd() {
  command -v systemctl >/dev/null 2>&1 || die "systemd (systemctl) is required"
}

# --- install ---------------------------------------------------------------

cmd_install() {
  require_root install
  require_systemd

  local mode="exit" listen=":15300" tun_addr="10.9.0.1/24" upstream="" bin="" password="${TSUBASA_PASSWORD:-}"
  local obfs=1 streams=1 fec=1 workers=2

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --mode) mode="$2"; shift 2 ;;
      --listen) listen="$2"; shift 2 ;;
      --tun-addr) tun_addr="$2"; shift 2 ;;
      --upstream) upstream="$2"; shift 2 ;;
      --bin) bin="$2"; shift 2 ;;
      --password) password="$2"; shift 2 ;;
      --workers) workers="$2"; shift 2 ;;
      --obfs) obfs=1; shift ;;
      --no-obfs) obfs=0; shift ;;
      --streams) streams=1; shift ;;
      --no-streams) streams=0; shift ;;
      --fec) fec=1; shift ;;
      --no-fec) fec=0; shift ;;
      *) die "unknown install option: $1" ;;
    esac
  done

  case "$mode" in
    exit)
      [[ -n "$bin" ]] || bin="$(command -v tsubasa-tun || true)"
      [[ -n "$bin" ]] || die "tsubasa-tun not found in PATH; install it or pass --bin PATH"
      ;;
    relay)
      [[ -n "$upstream" ]] || die "relay mode needs --upstream HOST:PORT (e.g. 127.0.0.1:51820)"
      [[ -n "$bin" ]] || bin="$(command -v tsubasa-server || true)"
      [[ -n "$bin" ]] || die "tsubasa-server not found in PATH; install it or pass --bin PATH"
      ;;
    *) die "--mode must be exit or relay" ;;
  esac
  [[ -x "$bin" ]] || die "not executable: $bin"

  mkdir -p "$ENV_DIR"
  chmod 700 "$ENV_DIR"

  if [[ -z "$password" && -f "$ENV_PATH" ]]; then
    password="$(sed -n 's/^TSUBASA_PASSWORD=//p' "$ENV_PATH" | head -n 1)"
  fi
  if [[ -z "$password" ]]; then
    read -r -s -p "TSUBASA_PASSWORD: " password
    echo
  fi
  [[ -n "$password" ]] || die "empty password"

  local flags
  if [[ "$mode" == "exit" ]]; then
    flags="-mode server -listen ${listen} -tun-addr ${tun_addr} -gateway"
    (( fec )) && flags+=" -fec"
    (( obfs )) && flags+=" -obfs"
    (( streams )) && flags+=" -streams"
  else
    flags="-listen ${listen} -upstream ${upstream} -workers ${workers}"
    (( fec )) && flags+=" -fec"
    (( obfs )) && flags+=" -obfs"
  fi

  umask 077
  cat >"$ENV_PATH" <<EOF
# Managed by tsubasa-server.sh. Keep this file root-only.
TSUBASA_PASSWORD=${password}
TSUBASA_FLAGS=${flags}
EOF
  chmod 600 "$ENV_PATH"

  cat >"$UNIT_PATH" <<EOF
[Unit]
Description=tsubasa (${mode} mode, managed by tsubasa-server.sh)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
EnvironmentFile=${ENV_PATH}
ExecStart=${bin} \$TSUBASA_FLAGS
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now "$SERVICE_NAME"

  if [[ "$mode" == "exit" ]] && [[ "$(sysctl -n net.ipv4.ip_forward 2>/dev/null || echo 1)" != "1" ]]; then
    note "warning: net.ipv4.ip_forward is 0; tsubasa-tun -gateway normally enables it, otherwise run:"
    note "  sysctl -w net.ipv4.ip_forward=1"
  fi

  note "installed ${SERVICE_NAME} (${mode}): $bin $flags"
  note "env: $ENV_PATH   unit: $UNIT_PATH"
  cmd_status
}

# --- lifecycle -------------------------------------------------------------

cmd_start()    { require_root start;   require_systemd; systemctl start "$SERVICE_NAME"; cmd_status; }
cmd_stop()     { require_root stop;    require_systemd; systemctl stop "$SERVICE_NAME"; }
cmd_restart()  { require_root restart; require_systemd; systemctl restart "$SERVICE_NAME"; cmd_status; }
cmd_logs()     { require_systemd; journalctl -u "$SERVICE_NAME" -n 200 -f; }

cmd_status() {
  require_systemd
  systemctl status "$SERVICE_NAME" --no-pager 2>/dev/null || true
  echo
  note "listening UDP ports:"
  if command -v ss >/dev/null 2>&1; then
    ss -lunp 2>/dev/null | grep -F "$(sed -n 's/.*-listen \([^ ]*\).*/\1/p' "$ENV_PATH" 2>/dev/null | head -n 1)" || echo "  (none matched the configured -listen)"
  fi
}

cmd_config() {
  [[ -f "$ENV_PATH" ]] || die "no $ENV_PATH (run: install)"
  sed -E 's/^(TSUBASA_PASSWORD=).*/\1********/' "$ENV_PATH"
}

cmd_uninstall() {
  require_root uninstall
  require_systemd
  systemctl disable --now "$SERVICE_NAME" 2>/dev/null || true
  rm -f "$UNIT_PATH"
  systemctl daemon-reload
  if [[ "${1:-}" == "--purge" ]]; then
    rm -rf "$ENV_DIR"
    note "removed $ENV_DIR"
  fi
  note "uninstalled $SERVICE_NAME"
}

usage() {
  awk 'NR>=6 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0"
}

main() {
  local cmd="${1:-}"
  shift || true
  case "$cmd" in
    install)   cmd_install "$@" ;;
    start)     cmd_start ;;
    stop)      cmd_stop ;;
    restart)   cmd_restart ;;
    status)    cmd_status ;;
    logs)      cmd_logs ;;
    config)    cmd_config ;;
    uninstall) cmd_uninstall "$@" ;;
    ""|-h|--help|help) usage ;;
    *) die "unknown command: $cmd (try: $0 --help)" ;;
  esac
}

main "$@"
