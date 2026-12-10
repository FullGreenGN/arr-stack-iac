variable "proxmox_endpoint" {
  description = "Proxmox VE API endpoint, including https:// and port 8006."
  type        = string
}

variable "proxmox_api_token" {
  description = "Proxmox API token in user@realm!tokenid=secret format."
  type        = string
  sensitive   = true
}

variable "proxmox_tls_insecure" {
  description = "Whether to skip TLS certificate verification for a self-signed Proxmox certificate."
  type        = bool
  default     = false
}

variable "proxmox_node" {
  description = "Proxmox node on which to create the template and VM."
  type        = string
}

variable "proxmox_ssh_user" {
  description = "Proxmox node account used by the provider for image import operations."
  type        = string
  default     = "root"
}

variable "image_datastore" {
  description = "Proxmox datastore for the Debian cloud image."
  type        = string
  default     = "local"
}

variable "vm_datastore" {
  description = "Proxmox datastore for the template, cloud-init drive, and VM disk."
  type        = string
  default     = "local-lvm"
}

variable "debian_cloud_image_url" {
  description = "Official Debian 13 generic cloud image URL."
  type        = string
  default     = "https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2"
}

variable "debian_cloud_image_sha512" {
  description = "SHA-512 checksum of the selected Debian 13 cloud image."
  type        = string
  default     = "8414e44f0a07f15e304020fdeae453fd4bccd68c4956172c77692fc4fb6431245414283335fab49c2d8ab4fd1ccec62324910a0bb743496b7eb3d5277e35e8dd"
}

variable "template_name" {
  description = "Name of the reusable Debian cloud-init template."
  type        = string
  default     = "arr-stack-debian-13-template"
}

variable "template_vm_id" {
  description = "Proxmox VM ID reserved for the Debian template."
  type        = number
  default     = 9000
}

variable "vm_name" {
  description = "Hostname and Proxmox name for the Arr stack VM."
  type        = string
  default     = "arr-stack"
}

variable "vm_id" {
  description = "Proxmox VM ID reserved for the Arr stack VM."
  type        = number
  default     = 9001
}

variable "vm_cpu_cores" {
  description = "Number of virtual CPU cores for the Arr stack VM."
  type        = number
  default     = 4
}

variable "vm_memory_mb" {
  description = "VM memory in MiB."
  type        = number
  default     = 8192
}

variable "vm_disk_gb" {
  description = "VM system disk size in GiB."
  type        = number
  default     = 64

  validation {
    condition     = var.vm_disk_gb >= 16
    error_message = "vm_disk_gb must be at least 16 GiB to fit the Debian cloud image."
  }
}

variable "network_bridge" {
  description = "Proxmox network bridge connected to the LAN."
  type        = string
  default     = "vmbr0"
}

variable "vm_ipv4_cidr" {
  description = "Static IPv4 address and prefix for the VM, for example 192.168.1.50/24."
  type        = string

  validation {
    condition     = can(cidrhost(var.vm_ipv4_cidr, 0))
    error_message = "vm_ipv4_cidr must be a valid IPv4 address and prefix."
  }
}

variable "vm_ipv4_gateway" {
  description = "IPv4 gateway for the VM."
  type        = string

  validation {
    condition     = can(cidrhost("${var.vm_ipv4_gateway}/32", 0))
    error_message = "vm_ipv4_gateway must be a valid IPv4 address."
  }
}

variable "dns_servers" {
  description = "DNS resolver IPv4 addresses for the VM."
  type        = list(string)
  default     = ["1.1.1.1", "1.0.0.1"]
}

variable "vm_ssh_user" {
  description = "Non-root cloud-init user used by Ansible."
  type        = string
  default     = "arrstack"
}

variable "vm_ssh_public_key_path" {
  description = "Local path to the SSH public key installed by cloud-init."
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "vm_ssh_private_key_path" {
  description = "Local path to the matching SSH private key used by Ansible."
  type        = string
  default     = "~/.ssh/id_ed25519"
}
