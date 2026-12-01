# NetBox → Proxmox provisioning with Semaphore, Terraform and Ansible

Create a virtual machine in [NetBox](https://github.com/netbox-community/netbox), set it to **staged**, and it gets built on [Proxmox VE](https://www.proxmox.com/) and configured, with no manual steps:

```
NetBox VM status -> staged
  └─ event rule + webhook (HMAC-SHA512)
       └─ Semaphore integration -> task template "Provision NetBox VM" (provision.yml)
            1. read the VM from NetBox, pick a Proxmox node if none is set
            2. terraform apply for this one guest (VM clone, LXC or OCI container)
            3. Ansible: role "base" + roles from the config context
            4. NetBox status -> active (or failed, with a journal entry)
```

DNS is outside this repo. If you sync NetBox IP addresses to your DNS server, for example with [Netbox-OctoDNS-syncer](https://github.com/jhuesser/octodns-webhook-listener), that keeps running alongside this pipeline. Ansible connects by IP, so it doesn't wait for DNS.

## Repository layout

| Path | What it is |
| --- | --- |
| `provision.yml` | The pipeline: one NetBox VM → Proxmox guest → configured |
| `stage-vm.yml` | Creates a VM in NetBox (free IP from an IP range, DNS name, disk), stages it and waits for the result |
| `terraform/proxmox/` | Terraform module for one guest ([bpg/proxmox](https://github.com/bpg/terraform-provider-proxmox)) |
| `collections/requirements.yml` | Roles applied to new guests come from the [homelab.core](https://github.com/jhuesser/homelab-ansible-collection) collection (`base`, `docker`, `patchmon`, ...). Short role names in NetBox resolve to `PROVISION_ROLE_COLLECTION` |
| `deploy-semaphore.yml` | Installs Semaphore + Postgres behind Traefik (Let's Encrypt via DigitalOcean DNS) |
| `semaphore-sso.yml` | Optional: Authentik login for Semaphore |
| `setup-proxmox.yml` | Creates the Proxmox user/role/token used for provisioning |
| `setup-pipeline.yml` | Creates the Semaphore project/template/integration and the NetBox webhook/event rule (plus the monthly "Update Odoo" schedule when `ODOO_HOST` is set) |
| `update-odoo.yml` | Updates an Odoo source install within its release branch: Proxmox snapshot, git pull, requirements, `-u all`, health check |
| `group_vars/all/env.yml` | All settings and their defaults (read from the environment or `.env`) |

## Setup

1. `cp .env.dist .env` and fill it in. Every setting can also be an environment variable.
2. Create an SSH key for the pipeline (it logs in to new guests):
   `mkdir -p .secrets && ssh-keygen -t ed25519 -N '' -f .secrets/provisioning_ed25519`
3. `ansible-playbook setup-proxmox.yml` creates `terraform@pve` with a limited role and writes its token to `.env`.
4. **Semaphore host:** create the VM in NetBox like any other guest and run `ansible-playbook provision.yml -e netbox_vm_id=<id>` locally. Without `PG_CONN_STR`, its Terraform state stays in `.state/`. Then run `ansible-playbook deploy-semaphore.yml`. You can also use any existing Ubuntu/Debian host.
5. Optional: `ansible-playbook semaphore-sso.yml` adds Authentik SSO.
6. Push this repository somewhere Semaphore can clone it, then run `ansible-playbook setup-pipeline.yml`.

Requirements on the machine running the playbooks: Ansible ≥ 2.16 with the `community.general`, `community.docker` and `ansible.posix` collections, plus the roles: `ansible-galaxy collection install -r collections/requirements.yml`. Semaphore installs them itself and its container already has Terraform.

**Private repo or mirror:** if Semaphore pulls this repo from a private Git server, set `SEMAPHORE_REPO_LOGIN` / `SEMAPHORE_REPO_PASSWORD` (e.g. a GitLab deploy token). `GIT_URL_REWRITES` lets `collections/requirements.yml` keep the public URL while Semaphore fetches from a private mirror (git `insteadOf`, stored as Semaphore secrets).

## Staging a VM from the command line

```sh
ansible-playbook stage-vm.yml -e name=myapp -e dry_run=true      # show what would be created
ansible-playbook stage-vm.yml -e name=myapp -e vcpus=2 -e memory=4096 -e disk_gb=32
ansible-playbook stage-vm.yml -e name=web -e kind=oci -e image=docker.io/library/nginx:alpine
ansible-playbook stage-vm.yml -e name=tool -e 'ip_range="Automation Services"' -e '{"roles":["docker"]}'
```

It takes the first free address from a NetBox IP range (matched by description, default `STAGE_IP_RANGE`) and skips addresses that answer a ping. It refuses names or DNS names that already exist, and prints the NetBox journal when done.

## NetBox conventions

- **VM:** needs a cluster, a primary IPv4 address (CIDR), vCPUs, memory and a virtual disk. The DNS name on the IP is used as the hostname.
- **Device (Proxmox node):** the device's *description* (or name) must be the Proxmox node name. If the VM has no device, the pipeline picks the online node with the most free memory (optionally limited by `PROVISION_NODES`) and writes the device back.
- **Disk datastore:** the first tag on the virtual disk, otherwise `provisioning.storage`, otherwise `PROVISION_STORAGE`.
- **Opt out:** VMs tagged `no-auto-provisioning` are never provisioned, even when staged.
- **Status flow:** `planned` → *staged* (triggers the pipeline) → `active` or `failed`. Each run writes a journal entry on the VM. To retry, fix the cause and set it to *staged* again.

### What gets built: the `provisioning` config context

NetBox merges config contexts from platforms, tags, clusters and the VM itself, so you set defaults once per platform and override them per VM:

```yaml
provisioning:
  kind: vm                 # vm | lxc | oci (default: from platform slug: lxc-* -> lxc, oci-* -> oci, else vm)

  # vm: clone of a cloud-init template (default: template named like the platform slug)
  template: ubuntu-24-04-lts-amd64
  agent: false             # enable the QEMU guest agent option

  # lxc: OS template volume, or a file name from the Proxmox appliance index (downloaded if missing)
  ostemplate: ubuntu-24.04-standard_24.04-2_amd64.tar.zst
  os_type: ubuntu

  # oci: application container from an OCI image (no Ansible)
  image: docker.io/library/nginx:alpine
  environment: {NGINX_PORT: "80"}
  entrypoint: null          # default: the image's entrypoint

  # optional overrides
  storage: local-zfs
  bridge: vmbr0
  vlan_id: 20
  gateway: 192.0.2.1
  dns_servers: [192.0.2.53]
  search_domain: example.com
  timezone: Europe/Zurich
  roles: [docker]          # extra roles after "base"
  base: true               # set false to skip the base role
  users:                   # extra admin users (passwordless sudo)
    - name: alice
      ssh_keys: ["ssh-ed25519 AAAA..."]
```

Tags named `ansible-<role>` on a VM also add that role. Role names without a dot are looked up in `PROVISION_ROLE_COLLECTION` (default `homelab.core`); a full name (`namespace.collection.role`) is used as it is.

## Safety

- **One Terraform state per VM** (Postgres workspace `netbox-vm-<id>`). A run only ever touches that one guest.
- **No takeovers or duplicates:** if a guest with the same name already exists in Proxmox and wasn't created by this pipeline, the run stops. Existing guests are never imported or rebuilt.
- **No destroy:** the run fails before applying if the plan would destroy or replace anything, for example after changing `kind` or the template.
- **Pipeline keeps SSH access:** the base role puts the pipeline's keys in `/etc/ssh/authorized_keys.d/<user>`. That way, a template that syncs `~/.ssh/authorized_keys` from a central list doesn't lock Ansible out. Add the provisioning public key to such a central list too, so the first login can't lose a race with the sync.
- **VM disks** are never smaller than the template's disk. Cross-node clones go through the template's shared datastore and are then moved to the target datastore.
- **Least privilege:** Terraform uses a dedicated Proxmox token without user-management rights. Secrets live in Semaphore's key store and variable group, not in the repository.

## Roadmap

- [ ] Decommissioning: status `decommissioning` → `terraform destroy` ([dangerzone!](https://i.giphy.com/media/v1.Y2lkPTc5MGI3NjExa201eGNwZzd1bjYwMWQ0dzY2MmNrcW5vNDc4bzBtdDZxdzE1bmJpbCZlcD12MV9pbnRlcm5hbF9naWZfYnlfaWQmY3Q9Zw/H8iL56bXGjVE4/giphy.gif))
- [ ] More roles (monitoring agent, …)
