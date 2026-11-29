output "vm_id" {
  description = "Proxmox VMID of the guest"
  value = one(concat(
    proxmox_virtual_environment_vm.guest[*].vm_id,
    proxmox_virtual_environment_container.guest[*].vm_id,
  ))
}

output "node" {
  value = var.guest.node
}

output "kind" {
  value = var.guest.kind
}
