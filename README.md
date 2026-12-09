# kir_pve

VM templates for a small home Proxmox VE host (about 10-12 VMs).
Templates are built from official cloud images and set up with cloud-init.
Everything is in git, not in clicks in the web UI.

| Image        | Template VMID | Source                                  |
|--------------|---------------|-----------------------------------------|
| `debian13`   | 9000          | Debian 13 trixie, `genericcloud`        |
| `ubuntu2404` | 9001          | Ubuntu 24.04 noble, `server-cloudimg`   |

## Layout

```
config.env           main settings (storage, bridge, user, ...)
images/*.conf        one file per template: name, VMID, image URL, checksums
common/packages.txt  packages for all templates
common/files/        files copied into every image
common/files-root-password/  extra files, only with a root password
keys/authorized_keys public SSH keys
snippets/*.yaml      cloud-init user-data for new VMs (optional)
scripts/             build-template.sh, new-vm.sh, rebuild-all.sh
systemd/             monthly rebuild timer
secrets/             not in git: root password
```

Three layers: the image has only what every VM needs, cloud-init makes each VM
unique (hostname, user, keys, network), and services go on top later (Ansible).

## Setup (on the Proxmox host, as root)

```bash
apt install libguestfs-tools
git clone <repo-url> /root/kir_pve && cd /root/kir_pve
```

1. Check `config.env`. Put local changes in `config.local.env`.
2. Add your public keys to `keys/authorized_keys`.
3. Optional: root password (also enables SSH password login for root):
   ```bash
   install -m 600 /dev/null secrets/root-password && vi secrets/root-password
   ```

## Usage

```bash
scripts/build-template.sh debian13
scripts/build-template.sh ubuntu2404

# DHCP, default size (+20G disk)
scripts/new-vm.sh debian13 101 test1 --start

# Static IP, more resources, Docker snippet
scripts/new-vm.sh ubuntu2404 102 docker1 --cores 4 --memory 4096 \
  --ip 192.168.1.52/24 --gw 192.168.1.1 --snippet docker-host.yaml --start
```

Run `scripts/new-vm.sh` without arguments to see all options.

Monthly rebuild:

```bash
cp systemd/rebuild-templates.* /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now rebuild-templates.timer
```

## VMID plan

- `100-199` - VMs
- `9000-9099` - templates (the scripts refuse to create VMs here)

## Notes

- VMs are always full clones, so templates can be deleted and rebuilt.
- `--snippet` uses `cicustom`, which replaces the user-data from Proxmox.
  `new-vm.sh` writes a per-VM copy (`vm-<vmid>-user.yaml`) with hostname,
  user and keys. Delete it by hand after you destroy the VM.
  Snippets need the `snippets` content type:
  `pvesm set local --content iso,vztmpl,backup,snippets`.
- For a cluster with different CPUs set `CPU_TYPE=x86-64-v3`.
- Use the Debian `generic` image instead of `genericcloud` if you need
  hardware passthrough (GPU, NIC, USB, HBA).
- Debug in a VM: `cloud-init status --long`, `/var/log/cloud-init.log`.
  From the host: `qm cloudinit dump <vmid> user`.
