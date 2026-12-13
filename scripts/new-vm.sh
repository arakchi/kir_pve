#!/usr/bin/env bash
# Create a new VM as a full clone of a template.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

usage() {
  cat <<EOF
Usage: $0 <image|template-vmid> <vmid> <name> [options]

Options:
  --cores N        CPU cores (default: from template)
  --memory MB      RAM in MB (default: from template)
  --disk SIZE      grow the disk by SIZE (default: +20G, "0" to skip)
  --ip CIDR        static IP, for example 192.168.1.50/24 (default: DHCP)
  --gw IP          gateway, required with --ip
  --dns IP         DNS server (default: settings of the host)
  --snippet FILE   cloud-init user-data from snippets/, for example base.yaml
  --start          start the VM at the end

Images: $(list_images | xargs)

Example:
  $0 debian13 101 web1 --cores 4 --memory 4096 --ip 192.168.1.50/24 --gw 192.168.1.1 --start
EOF
  exit 1
}

[[ $# -ge 3 ]] || usage

image=$1 vmid=$2 name=$3
shift 3

cores="" memory="" disk="+20G" ip="" gw="" dns="" snippet="" start=0
while [[ $# -gt 0 ]]; do
  opt=$1
  case $opt in
    --start) start=1; shift; continue ;;
    -h|--help) usage ;;
  esac
  [[ $# -ge 2 ]] || die "option $opt needs a value"
  case $opt in
    --cores)   cores=$2 ;;
    --memory)  memory=$2 ;;
    --disk)    disk=$2 ;;
    --ip)      ip=$2 ;;
    --gw)      gw=$2 ;;
    --dns)     dns=$2 ;;
    --snippet) snippet=$2 ;;
    *) die "unknown option: $opt" ;;
  esac
  shift 2
done

require_root
require_cmd qm pvesm
load_config

# Check all input first, so that an error does not leave a half-made VM.
[[ $vmid =~ ^[0-9]+$ ]] || die "vmid must be a number: $vmid"
(( vmid < 9000 || vmid > 9099 )) || die "VMIDs 9000-9099 are for templates"
! qm status "$vmid" >/dev/null 2>&1 || die "VMID $vmid already exists"
[[ $name =~ ^[a-zA-Z0-9-]+$ ]] || die "name must use only letters, digits and '-' (it is also the hostname)"
[[ -z $cores || $cores =~ ^[0-9]+$ ]] || die "--cores must be a number"
[[ -z $memory || $memory =~ ^[0-9]+$ ]] || die "--memory must be a number"
[[ -z $ip || -n $gw ]] || die "--ip needs --gw"
[[ -z $gw || -n $ip ]] || die "--gw needs --ip"

if [[ $image =~ ^[0-9]+$ ]]; then
  template=$image
else
  load_image "$image"
  template=$VMID
fi
is_template "$template" || die "template $template not found. Build it with build-template.sh"

if [[ -n $snippet ]]; then
  snippet_src="$REPO_DIR/snippets/$snippet"
  keys_file=$(abs_path "$SSH_KEYS_FILE")
  [[ -f $snippet_src ]] || die "snippet not found: $snippet_src"
  [[ -n $(strip_comments "$keys_file") ]] || die "no public keys in $keys_file"
  pvesm status --content snippets | awk 'NR > 1 { print $1 }' | grep -qx "$SNIPPETS_STORAGE" \
    || die "storage '$SNIPPETS_STORAGE' has no 'snippets' content type. Fix: pvesm set $SNIPPETS_STORAGE --content iso,vztmpl,backup,snippets"
fi

log "Cloning template $template to VM $vmid ($name)"
qm clone "$template" "$vmid" --name "$name" --full

if [[ $disk != 0 ]]; then
  qm resize "$vmid" scsi0 "$disk"
fi

set_args=()

# A clone copies the tags of the template. Remove the "template" tag and keep
# the others, if there are any.
tags=$(qm config "$vmid" | sed -n 's/^tags: //p')
new_tags=$(tr ';' '\n' <<< "$tags" | sed '/^template$/d' | paste -sd ';' -)
if [[ -z $new_tags && -n $tags ]]; then
  set_args+=(--delete tags)
elif [[ $new_tags != "$tags" ]]; then
  set_args+=(--tags "$new_tags")
fi

if [[ -n $memory ]]; then
  set_args+=(--memory "$memory")
fi
if [[ -n $cores ]]; then
  # Network queues should match the cores. Change only the queues in the
  # current net0, otherwise the VM gets a new MAC address.
  net0=$(qm config "$vmid" | sed -n 's/^net0: //p')
  if [[ $net0 == *queues=* ]]; then
    net0=$(sed -E "s/queues=[0-9]+/queues=$cores/" <<< "$net0")
  else
    net0="$net0,queues=$cores"
  fi
  set_args+=(--cores "$cores" --net0 "$net0")
fi
if [[ -n $ip ]]; then
  set_args+=(--ipconfig0 "ip=$ip,gw=$gw")
fi
if [[ -n $dns ]]; then
  set_args+=(--nameserver "$dns")
fi

if [[ -n $snippet ]]; then
  # cicustom replaces the user-data from Proxmox, so the user, keys and
  # hostname go into a copy of the snippet for this VM. Network settings
  # (ipconfig0) are separate and still work.
  snippet_file="vm-$vmid-user.yaml"
  log "Writing $SNIPPETS_DIR/$snippet_file"
  awk -v host="$name" -v user="$CI_USER" -v keys_file="$keys_file" '
    BEGIN {
      while ((getline k < keys_file) > 0)
        if (k !~ /^[[:space:]]*(#|$)/) keys[++n] = k
    }
    /__SSH_KEY__/ {
      for (i = 1; i <= n; i++) { line = $0; sub(/__SSH_KEY__/, keys[i], line); print line }
      next
    }
    { gsub(/__HOSTNAME__/, host); gsub(/__CI_USER__/, user); print }
  ' "$snippet_src" > "$SNIPPETS_DIR/$snippet_file"
  set_args+=(--cicustom "user=$SNIPPETS_STORAGE:snippets/$snippet_file")
fi

if [[ ${#set_args[@]} -gt 0 ]]; then
  qm set "$vmid" "${set_args[@]}"
fi

if [[ $start -eq 1 ]]; then
  log "Starting VM $vmid"
  qm start "$vmid"
fi

log "Done: VM $vmid ($name)"
