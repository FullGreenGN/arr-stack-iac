terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.125.1"
    }
  }
}

provider "proxmox" {
  endpoint  = var.proxmox_endpoint
  api_token = var.proxmox_api_token
  insecure  = var.proxmox_tls_insecure

  ssh {
    username = var.proxmox_ssh_user
    agent    = true
  }
}

resource "proxmox_download_file" "debian_cloud_image" {
  content_type       = "iso"
  datastore_id       = var.image_datastore
  node_name          = var.proxmox_node
  file_name          = "debian-13-genericcloud-amd64.qcow2.img"
  url                = var.debian_cloud_image_url
  checksum           = var.debian_cloud_image_sha512
  checksum_algorithm = "sha512"
}

resource "proxmox_virtual_environment_vm" "debian_template" {
  name        = var.template_name
  description = "Debian 13 cloud-init template managed by OpenTofu"
  node_name   = var.proxmox_node
  vm_id       = var.template_vm_id
  template    = true
  started     = false

  cpu {
    cores = 2
  }

  memory {
    dedicated = 2048
  }

  disk {
    datastore_id = var.vm_datastore
    file_id      = proxmox_download_file.debian_cloud_image.id
    interface    = "scsi0"
    iothread     = true
    discard      = "on"
    size         = 16
  }

  initialization {
    datastore_id = var.vm_datastore

    ip_config {
      ipv4 {
        address = "dhcp"
      }
    }
  }

  network_device {
    bridge = var.network_bridge
    model  = "virtio"
  }

  operating_system {
    type = "l26"
  }
}

resource "proxmox_virtual_environment_vm" "arr_stack" {
  name        = var.vm_name
  description = "Arr stack Docker host managed by OpenTofu"
  node_name   = var.proxmox_node
  vm_id       = var.vm_id
  on_boot     = true
  started     = true

  clone {
    vm_id = proxmox_virtual_environment_vm.debian_template.vm_id
    full  = true
  }

  cpu {
    cores = var.vm_cpu_cores
  }

  memory {
    dedicated = var.vm_memory_mb
  }

  disk {
    datastore_id = var.vm_datastore
    interface    = "scsi0"
    iothread     = true
    discard      = "on"
    size         = var.vm_disk_gb
  }

  initialization {
    datastore_id = var.vm_datastore

    dns {
      servers = var.dns_servers
    }

    ip_config {
      ipv4 {
        address = var.vm_ipv4_cidr
        gateway = var.vm_ipv4_gateway
      }
    }

    user_account {
      username = var.vm_ssh_user
      keys     = [trimspace(file(pathexpand(var.vm_ssh_public_key_path)))]
    }
  }

  network_device {
    bridge = var.network_bridge
    model  = "virtio"
  }

  operating_system {
    type = "l26"
  }

  depends_on = [proxmox_virtual_environment_vm.debian_template]
}

output "vm_ipv4" {
  description = "Configured static IPv4 address of the Arr stack VM."
  value       = split("/", var.vm_ipv4_cidr)[0]
}

output "vm_id" {
  description = "Proxmox VM ID of the Arr stack host."
  value       = proxmox_virtual_environment_vm.arr_stack.vm_id
}

output "ssh_username" {
  description = "Cloud-init SSH user configured on the VM."
  value       = var.vm_ssh_user
}

output "ssh_private_key_path" {
  description = "Local private key path used by Ansible to access the VM."
  value       = pathexpand(var.vm_ssh_private_key_path)
}
