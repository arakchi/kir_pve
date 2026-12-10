#!/usr/bin/env bash
# Rebuild all templates. The systemd timer runs it once a month.
# If one image fails, the others are still built.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

failed=()
for image in $(list_images); do
  log "Building $image"
  "$REPO_DIR/scripts/build-template.sh" "$image" || failed+=("$image")
done

if [[ ${#failed[@]} -gt 0 ]]; then
  die "failed: ${failed[*]}"
fi
log "All templates are rebuilt"
