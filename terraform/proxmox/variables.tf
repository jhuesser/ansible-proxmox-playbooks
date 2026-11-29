variable "guest" {
  description = "One guest, rendered from NetBox by provision.yml"
  type = object({
    kind        = string # vm | lxc | oci
    name        = string
    node        = string
    description = optional(string, "")
    tags        = optional(list(string), [])
    on_boot     = optional(bool, true)

    cores   = number
    memory  = number # MiB
    disk_gb = number
    storage = string

    bridge        = string
    vlan_id       = optional(number)
    ipv4_cidr     = string # 192.0.2.10/24
    gateway       = string
    dns_servers   = optional(list(string), [])
    search_domain = optional(string, "")

    ssh_user        = optional(string, "root")
    ssh_public_keys = optional(list(string), [])

    # vm
    template_vm_id = optional(number)
    template_node  = optional(string)
    clone_storage  = optional(string) # shared datastore for cross-node clones (default: storage)
    agent          = optional(bool, false)

    # lxc
    ostemplate = optional(string)
    os_type    = optional(string, "ubuntu")

    # oci
    oci_reference    = optional(string)
    template_storage = optional(string, "local")
    environment      = optional(map(string), {})
    entrypoint       = optional(string) # default: the image's entrypoint
  })

  validation {
    condition     = contains(["vm", "lxc", "oci"], var.guest.kind)
    error_message = "guest.kind must be vm, lxc or oci."
  }
  validation {
    condition     = var.guest.kind != "vm" || var.guest.template_vm_id != null
    error_message = "A vm needs template_vm_id."
  }
  validation {
    condition     = var.guest.kind != "lxc" || var.guest.ostemplate != null
    error_message = "An lxc needs ostemplate."
  }
  validation {
    condition     = var.guest.kind != "oci" || var.guest.oci_reference != null
    error_message = "An oci container needs oci_reference."
  }
}
