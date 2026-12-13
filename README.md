# kir_pve

VM templates for a small home Proxmox VE server with about 10-12 VMs.
The templates are built from official cloud images and configured with
cloud-init. All settings are kept in git, not in the web UI.

| Image        | Template VMID | Source                                  |
|--------------|---------------|-----------------------------------------|
| `debian13`   | 9000          | Debian 13 trixie, `genericcloud`        |
| `ubuntu2604` | 9001          | Ubuntu 26.04 resolute, `server-cloudimg`|

## How it works

The repository uses three levels of VM setup. The template has only what every
VM needs, so it changes rarely. Cloud-init makes each VM unique: at the first
boot it sets the hostname, user, SSH keys and network. Services inside the VMs
are the third level, and we plan to manage them with Ansible later.

## What is where

```
config.env           main settings: storage, bridge, user and so on
images/*.conf        one file per template: name, VMID, image URL
common/packages.txt  packages for every template
common/files/        files copied into every image
common/files-root-password/  extra files, used only with a root password
keys/authorized_keys public SSH keys for the VMs
snippets/*.yaml      optional cloud-init user-data for new VMs
scripts/             build-template.sh, new-vm.sh, rebuild-all.sh
systemd/             timer for the monthly rebuild
secrets/             root password, not in git
```

## Setup

Run everything on the Proxmox host as root.

1. Install the image tools and clone the repository:
   ```bash
   apt install libguestfs-tools
   git clone <repo-url> /root/kir_pve && cd /root/kir_pve
   ```
2. The main settings are in `config.env`. Check the storage and bridge names.
   Put your own changes in `config.local.env`, it is not tracked by git.
3. Add your public SSH keys to `keys/authorized_keys`.
4. Optional: put a root password in `secrets/root-password`. The build will
   then also allow root to log in over SSH with this password.
   ```bash
   install -m 600 /dev/null secrets/root-password && vi secrets/root-password
   ```

## Usage

Build the templates:

```bash
scripts/build-template.sh debian13
scripts/build-template.sh ubuntu2604
```

Create a VM. Without options it gets an address from DHCP and 20 GB of extra disk:

```bash
scripts/new-vm.sh debian13 101 test1 --start
```

Create a VM with more resources, a static IP and the Docker snippet:

```bash
scripts/new-vm.sh ubuntu2604 102 docker1 --cores 4 --memory 4096 \
  --ip 192.168.1.52/24 --gw 192.168.1.1 --snippet docker-host.yaml --start
```

Run `scripts/new-vm.sh` without arguments to see all options.

Turn on the monthly rebuild, so that the templates get fresh updates:

```bash
cp systemd/rebuild-templates.* /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now rebuild-templates.timer
```

## VMID numbers

Normal VMs use 100-199 and templates use 9000-9099. The scripts do not let you
create a normal VM in the template range.

## Good to know

VMs are always full clones. They do not depend on the template, so you can
delete and rebuild a template at any time.

Cloud images have almost no free space, and apt fails without it. That is why
the build makes the template disk 2 GB bigger than the image (`IMAGE_GROW` in
`config.env`).

IPv6 is turned off in the templates, so new VMs use only IPv4. If you need
IPv6, delete `99-disable-ipv6.conf` and `disable-ipv6.conf` in `common/files/`
and rebuild the templates.

The `--snippet` option uses `cicustom`, which fully replaces the user-data from
Proxmox. Because of this, the user and SSH key fields in the web UI stop working
for that VM. `new-vm.sh` writes a copy of the snippet for each VM
(`vm-<vmid>-user.yaml`) and puts the hostname, user and keys into it. This file
stays on the host after you delete the VM, so remove it by hand. The storage
also needs the `snippets` content type:
`pvesm set local --content iso,vztmpl,backup,snippets`.

`CPU_TYPE=host` gives the best speed on a single host. In a cluster with
different CPUs, use `x86-64-v3` so that VMs can move between the nodes.

The Debian `genericcloud` image has no drivers for real hardware. If you need
to pass a GPU, network card, USB or HBA to a VM, use the `generic` image.

If cloud-init does not work as expected, run `cloud-init status --long` in the
VM and check `/var/log/cloud-init.log`. On the host,
`qm cloudinit dump <vmid> user` shows what Proxmox passes to the VM.
