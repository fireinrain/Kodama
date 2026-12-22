#!/usr/bin/env bash
set -euo pipefail

# Build/refresh the bundled yamabiko cores used by Kodama.
#
# Usage:
#   scripts/update-bundled-core.sh                       # latest release, both arches
#   scripts/update-bundled-core.sh v301.1.1              # specific tag/version
#   YAMABIKO_SRC=/path/to/yamabiko scripts/update-bundled-core.sh
#   YAMABIKO_ARCHES="arm64 amd64" scripts/update-bundled-core.sh
#
# Official yamabiko releases currently do not publish darwin/amd64 assets, so we
# build darwin cores from source. This script is used locally and by GitHub Actions.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$ROOT/Kodama/Resources/Core"
REPO="${YAMABIKO_REPO:-https://github.com/AFK-in-RL/yamabiko.git}"
VERSION="${1:-${YAMABIKO_VERSION:-latest}}"
SRC="${YAMABIKO_SRC:-}"
GO_BIN="${GO_BIN:-go}"
# Space-separated Go arches: arm64 amd64
ARCHES="${YAMABIKO_ARCHES:-arm64 amd64}"

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 1; }; }
need "$GO_BIN"
need git
need curl
need python3

resolve_version() {
  if [[ "$VERSION" != "latest" ]]; then
    echo "$VERSION"
    return
  fi
  local tag
  tag="$(curl -fsSL "https://api.github.com/repos/AFK-in-RL/yamabiko/releases/latest" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')"
  if [[ -z "$tag" || "$tag" == "None" ]]; then
    echo "failed to resolve latest yamabiko release tag" >&2
    exit 1
  fi
  echo "$tag"
}

TAG="$(resolve_version)"
echo "==> bundling yamabiko $TAG (arches: $ARCHES)"

cleanup() {
  if [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup EXIT

if [[ -z "$SRC" ]]; then
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/kodama-yamabiko.XXXXXX")"
  echo "==> cloning $REPO ($TAG)"
  git clone --depth 1 --branch "$TAG" "$REPO" "$TMP_DIR/yamabiko"
  SRC="$TMP_DIR/yamabiko"
fi

if [[ ! -d "$SRC/cmd/yamabiko" ]]; then
  echo "YAMABIKO_SRC does not look like a yamabiko checkout: $SRC" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"

build_one() {
  local goarch="$1" out="$2"
  echo "==> building darwin/$goarch -> $OUT_DIR/$out"
  (
    cd "$SRC"
    GOTOOLCHAIN="${GOTOOLCHAIN:-auto}" CGO_ENABLED=0 GOOS=darwin GOARCH="$goarch" \
      "$GO_BIN" build -trimpath -ldflags "-s -w" -o "$OUT_DIR/$out" ./cmd/yamabiko
  )
  chmod 0755 "$OUT_DIR/$out"
}

for arch in $ARCHES; do
  case "$arch" in
    arm64) build_one arm64 yamabiko-arm64 ;;
    amd64|x86_64) build_one amd64 yamabiko-x86_64 ;;
    *) echo "unsupported arch: $arch (use arm64 or amd64)" >&2; exit 1 ;;
  esac
done

echo "==> versions"
if [[ -x "$OUT_DIR/yamabiko-x86_64" ]]; then "$OUT_DIR/yamabiko-x86_64" -version || true; fi
if [[ -x "$OUT_DIR/yamabiko-arm64" && "$(uname -m)" == "arm64" ]]; then "$OUT_DIR/yamabiko-arm64" -version || true; fi

echo "==> sha256"
(
  cd "$OUT_DIR"
  files=()
  [[ -f yamabiko-arm64 ]] && files+=(yamabiko-arm64)
  [[ -f yamabiko-x86_64 ]] && files+=(yamabiko-x86_64)
  if [[ ${#files[@]} -gt 0 ]]; then shasum -a 256 "${files[@]}"; fi
)

cat > "$OUT_DIR/VERSION.txt" <<EOF
source=$REPO
tag=$TAG
arches=$ARCHES
built_at=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
EOF

echo "==> bundled cores updated in $OUT_DIR"
