terraform {
  required_version = ">= 1.6"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.122.0"
    }
  }

  # Connection string comes from PG_CONN_STR. provision.yml replaces this with
  # a local backend (backend_override.tf) when PG_CONN_STR is empty.
  backend "pg" {}
}

# Endpoint and credentials come from PROXMOX_VE_ENDPOINT, PROXMOX_VE_API_TOKEN
# and PROXMOX_VE_INSECURE, which provision.yml sets.
provider "proxmox" {}
