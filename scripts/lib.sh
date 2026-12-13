# shellcheck shell=bash
# Helper functions for all scripts. Load it with "source", do not run it.

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log()  { echo "==> $*"; }
warn() { echo "WARNING: $*" >&2; }
die()  { echo "ERROR: $*" >&2; exit 1; }

require_root() {
  [[ $EUID -eq 0 ]] || die "run this script as root on the Proxmox host"
}

require_cmd() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || die "command not found: $cmd"
  done
}

# Load config.env, then config.local.env, so that local values win.
load_config() {
  # shellcheck source=../config.env
  source "$REPO_DIR/config.env"
  if [[ -f "$REPO_DIR/config.local.env" ]]; then
    # shellcheck disable=SC1091
    source "$REPO_DIR/config.local.env"
  fi
}

# Make a path absolute. Relative paths start at the repository root.
abs_path() {
  if [[ $1 == /* ]]; then echo "$1"; else echo "$REPO_DIR/$1"; fi
}

# Print a file without comments and empty lines.
strip_comments() {
  grep -Ev '^[[:space:]]*(#|$)' "$1" || true
}

# Print the names of all images (file names in images/ without .conf).
list_images() {
  local f
  for f in "$REPO_DIR"/images/*.conf; do
    basename "$f" .conf
  done
}

# Read images/<name>.conf and check that the required values are set.
load_image() {
  local file="$REPO_DIR/images/$1.conf"
  [[ -f $file ]] || die "unknown image '$1'. Known images: $(list_images | xargs)"
  NAME="" VMID="" URL="" SUMS_URL="" EXTRA_PACKAGES=""
  # Number of the root partition, the same in Debian and Ubuntu images.
  ROOT_PART=1
  # shellcheck disable=SC1090
  source "$file"
  [[ -n $NAME && -n $VMID && -n $URL && -n $SUMS_URL ]] \
    || die "$file must set NAME, VMID, URL and SUMS_URL"
}

# Succeed if the VM exists and is a template.
is_template() {
  qm config "$1" 2>/dev/null | grep -q '^template: 1'
}
