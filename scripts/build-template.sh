#!/usr/bin/env bash
# Build a Proxmox VM template from an official cloud image. The script
# downloads and checks the image, adds our packages and files to a copy
# of it, and creates a template from that copy.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

usage() {
  cat <<EOF
Usage: $0 <image>

Build the template described in images/<image>.conf.
An old template with the same VMID is deleted first.

Images: $(list_images | xargs)
EOF
  exit 1
}

[[ $# -eq 1 && $1 != -h && $1 != --help ]] || usage

require_root
require_cmd qm wget virt-customize guestfish qemu-img sha256sum sha512sum
load_config
load_image "$1"

keys_file=$(abs_path "$SSH_KEYS_FILE")
root_pw_file=$(abs_path "$ROOT_PASSWORD_FILE")
cache_dir=$(abs_path "$CACHE_DIR")

[[ -f $keys_file ]] || die "keys file not found: $keys_file"
[[ -n $(strip_comments "$keys_file") ]] || die "no public keys in $keys_file"

# The old template will be deleted, so make sure this VMID is not a normal VM.
if qm status "$VMID" >/dev/null 2>&1 && ! is_template "$VMID"; then
  die "VMID $VMID is a normal VM, not a template. Refusing to delete it."
fi

mkdir -p "$cache_dir/build"
image_name=$(basename "$URL")
image_file="$cache_dir/$image_name"
sums_file="$cache_dir/$NAME.$(basename "$SUMS_URL")"
work_file="$cache_dir/build/$NAME.qcow2"
clean_keys=$(mktemp)
trap 'rm -f "$clean_keys" "$work_file"' EXIT

# Step 1: download. With "-N" wget skips the image if the local copy is
# up to date.
log "Downloading $URL"
wget -q --show-progress -N -P "$cache_dir" "$URL"
wget -q -O "$sums_file" "$SUMS_URL"

# Step 2: check the checksum.
case $(basename "$SUMS_URL") in
  SHA512SUMS) sum_cmd=sha512sum ;;
  SHA256SUMS) sum_cmd=sha256sum ;;
  *) die "unknown checksum file: $SUMS_URL" ;;
esac
# Debian lines look like "<hash>  <file>", Ubuntu lines like "<hash> *<file>".
expected=$(awk -v f="$image_name" '{ n = $2; sub(/^\*/, "", n) } n == f { print $1 }' "$sums_file")
[[ -n $expected ]] || die "no checksum for $image_name in $SUMS_URL"
log "Checking $sum_cmd"
actual=$($sum_cmd "$image_file" | awk '{ print $1 }')
if [[ $expected != "$actual" ]]; then
  rm -f "$image_file"
  die "checksum mismatch, the file was deleted. Run the script again."
fi

# Step 3: work on a copy, so that the download stays clean for the next build.
cp "$image_file" "$work_file"

# Cloud images have little free space, and apt can fail without it. Make the
# disk bigger, then grow the root partition and its file system in place.
# Do not use virt-resize here: it changes the partition numbers, and then GRUB
# cannot find its files and the VM does not boot.
if [[ $IMAGE_GROW != 0 ]]; then
  log "Growing the image by $IMAGE_GROW"
  qemu-img resize -q -f qcow2 "$work_file" "+$IMAGE_GROW"

  # Take the size from the line "virtual size: 5 GiB (5368709120 bytes)".
  # Newer QEMU also prints the size of the file itself, but with indent.
  size=$(qemu-img info "$work_file" | sed -n 's/^virtual size: .*(\([0-9]*\) bytes).*/\1/p')
  [[ -n $size ]] || die "cannot read the size of $work_file"

  # The last 33 sectors of the disk hold the backup partition table (GPT).
  last_sector=$((size / 512 - 34))
  guestfish --rw --format=qcow2 -a "$work_file" <<EOF
run
part-expand-gpt /dev/sda
part-resize /dev/sda $ROOT_PART $last_sector
e2fsck /dev/sda$ROOT_PART correct:true
resize2fs /dev/sda$ROOT_PART
EOF
fi

# Step 4: update the system, install packages and copy files with virt-customize.
read -ra pkgs <<< "$(strip_comments "$REPO_DIR/common/packages.txt" | xargs) $EXTRA_PACKAGES"
pkg_list=$(IFS=,; echo "${pkgs[*]}")

args=(-a "$work_file" --update --install "$pkg_list")

# Copy all files from a directory into the image and make them owned by root.
add_files() {
  local src_dir=$1 file dest
  while IFS= read -r -d '' file; do
    dest="/${file#"$src_dir"/}"
    args+=(--mkdir "$(dirname "$dest")" --upload "$file:$dest"
           --run-command "chown root:root '$dest' && chmod 0644 '$dest'")
  done < <(find "$src_dir" -type f -print0 | sort -z)
}

add_files "$REPO_DIR/common/files"

if [[ -f $root_pw_file ]]; then
  log "Found $root_pw_file: setting root password, enabling SSH password login"
  [[ $(stat -c %a "$root_pw_file") == 600 ]] || warn "$root_pw_file should have mode 600"
  args+=(--root-password "file:$root_pw_file")
  add_files "$REPO_DIR/common/files-root-password"
fi

# Clean the apt cache and empty the machine-id. Each clone then creates its
# own id at the first boot; with a shared id clones could get the same DHCP address.
args+=(--run-command "apt-get clean" --truncate /etc/machine-id)

log "Customizing image (this takes a few minutes)"
virt-customize "${args[@]}"

# Step 5: replace the old template. Notes on the settings below:
# virtio-scsi-single with iothread gives each disk its own I/O thread.
# cache=none is safe on power loss; writeback is faster but can lose data.
# The serial console is needed because cloud images write their console there.
if qm status "$VMID" >/dev/null 2>&1; then
  log "Deleting old template $VMID"
  qm destroy "$VMID" --purge
fi

strip_comments "$keys_file" > "$clean_keys"

log "Creating template $VMID ($NAME)"
qm create "$VMID" --name "$NAME" --ostype l26 \
  --machine q35 \
  --cpu "$CPU_TYPE" --sockets 1 --cores "$VM_CORES" \
  --memory "$VM_MEMORY" --balloon 0 \
  --scsihw virtio-scsi-single \
  --net0 "virtio,bridge=$BRIDGE,queues=$VM_CORES,firewall=0" \
  --agent enabled=1,fstrim_cloned_disks=1 \
  --serial0 socket --vga serial0 \
  --tags template \
  --description "Built $(date -I) from $URL"

qm set "$VMID" --scsi0 "$STORAGE:0,import-from=$work_file,iothread=1,discard=on,ssd=1,cache=none,aio=io_uring"
qm set "$VMID" --ide2 "$STORAGE:cloudinit" --boot order=scsi0
qm set "$VMID" --ciuser "$CI_USER" --sshkeys "$clean_keys" --ipconfig0 ip=dhcp
qm template "$VMID"

log "Done: template $VMID ($NAME)"
