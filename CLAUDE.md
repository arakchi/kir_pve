# CLAUDE.md

Proxmox VE VM templates (Debian 13, Ubuntu 26.04) from cloud images, for a small
home setup: one host, about 10-12 VMs. See `README.md` for usage and notes.

## Rules

- Talk to the user in Russian. No emoji, no long dashes, ASCII quotes only.
- Code, comments and docs in English, simple B1-B2 level, short.
  Instructions: short imperative sentences and lists. Explanations: short
  connected sentences, not fragments. Keep both brief, no padding.
- Bash scripts: `set -euo pipefail`, check arguments, clear error messages.
  Shared helpers live in `scripts/lib.sh`.
- Never commit secrets (`secrets/`, `.env`, `config.local.env`) or images.
  Public keys are fine. No real secrets in snippets.

## Decisions

- One host: `CPU_TYPE=host`. Default user `admin`.
- SSH: keys for user and root; optional root password via `secrets/root-password`.
- Network: DHCP by default, static IP with `new-vm.sh --ip/--gw`. IPv6 is off
  in the templates (sysctl and a systemd-networkd drop-in).
- Snippets are rendered per VM by `new-vm.sh` (cicustom replaces Proxmox user-data).
- Keep it simple: no Terraform/Packer at this size. Ansible later for services.
