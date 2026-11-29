locals {
  g           = var.guest
  dns_servers = length(local.g.dns_servers) > 0 ? local.g.dns_servers : null
  dns_domain  = local.g.search_domain != "" ? local.g.search_domain : null
}

# ---------------------------------------------------------------- VM (clone)
resource "proxmox_virtual_environment_vm" "guest" {
  count = local.g.kind == "vm" ? 1 : 0

  name        = local.g.name
  node_name   = local.g.node
  description = local.g.description
  tags        = local.g.tags
  on_boot     = local.g.on_boot

  stop_on_destroy = true

  clone {
    vm_id     = local.g.template_vm_id
    node_name = local.g.template_node
    # Proxmox only clones across nodes onto shared storage; the disk block
    # below then moves the disk to the target datastore.
    datastore_id = coalesce(local.g.clone_storage, local.g.storage)
    full         = true
  }

  agent {
    enabled = local.g.agent
  }

  cpu {
    cores = local.g.cores
    type  = "host"
  }

  memory {
    dedicated = local.g.memory
  }

  disk {
    interface    = "scsi0"
    datastore_id = local.g.storage
    size         = local.g.disk_gb
    iothread     = true
    discard      = "on"
  }

  network_device {
    bridge  = local.g.bridge
    vlan_id = local.g.vlan_id
  }

  initialization {
    datastore_id = local.g.storage

    ip_config {
      ipv4 {
        address = local.g.ipv4_cidr
        gateway = local.g.gateway
      }
    }

    dns {
      servers = local.dns_servers
      domain  = local.dns_domain
    }

    user_account {
      username = local.g.ssh_user
      keys     = local.g.ssh_public_keys
    }
  }

  lifecycle {
    # The template is only used once; changing it must not rebuild the guest.
    ignore_changes = [clone, initialization[0].user_account]
  }
}

# ------------------------------------------------------- OCI image (app CTs)
resource "proxmox_oci_image" "image" {
  count = local.g.kind == "oci" ? 1 : 0

  node_name    = local.g.node
  datastore_id = local.g.template_storage
  reference    = local.g.oci_reference
  # One image file per guest, so guests sharing an image never collide;
  # adopt a leftover file of the same name instead of failing.
  file_name           = "${local.g.name}-oci.tar"
  overwrite_unmanaged = true
}

# --------------------------------------------------- LXC / OCI container
resource "proxmox_virtual_environment_container" "guest" {
  count = local.g.kind == "vm" ? 0 : 1

  node_name     = local.g.node
  description   = local.g.description
  tags          = local.g.tags
  start_on_boot = local.g.on_boot
  started       = true
  unprivileged  = true

  features {
    nesting = true
  }

  cpu {
    cores = local.g.cores
  }

  memory {
    dedicated = local.g.memory
  }

  disk {
    datastore_id = local.g.storage
    size         = local.g.disk_gb
  }

  network_interface {
    name    = "eth0"
    bridge  = local.g.bridge
    vlan_id = local.g.vlan_id
    # OCI application containers have no network client; Proxmox configures them
    host_managed = local.g.kind == "oci"
  }

  operating_system {
    template_file_id = local.g.kind == "oci" ? proxmox_oci_image.image[0].id : local.g.ostemplate
    type             = local.g.kind == "oci" ? "unmanaged" : local.g.os_type
  }

  environment_variables = local.g.kind == "oci" && length(local.g.environment) > 0 ? local.g.environment : null

  # OCI application containers run their entrypoint on the console
  console {
    type = local.g.kind == "oci" ? "console" : "tty"
  }

  initialization {
    hostname   = local.g.name
    entrypoint = local.g.kind == "oci" ? local.g.entrypoint : null

    ip_config {
      ipv4 {
        address = local.g.ipv4_cidr
        gateway = local.g.gateway
      }
    }

    dns {
      servers = local.dns_servers
      domain  = local.dns_domain
    }

    dynamic "user_account" {
      for_each = local.g.kind == "lxc" ? [1] : []
      content {
        keys = local.g.ssh_public_keys
      }
    }
  }

  lifecycle {
    # Entrypoint and environment come from the OCI image at creation time;
    # never strip them on later updates.
    ignore_changes = [
      operating_system,
      initialization[0].user_account,
      initialization[0].entrypoint,
      environment_variables,
    ]
  }
}
