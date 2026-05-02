variable "proxmox_url" {
  type        = string
  description = "Proxmox API URL, e.g. https://crocus:8006/api2/json"
}

variable "proxmox_api_token_id" {
  type        = string
  description = "Proxmox API token id, e.g. root@pam!packer"
  sensitive   = true
}

variable "proxmox_api_token_secret" {
  type        = string
  description = "Proxmox API token secret"
  sensitive   = true
}

variable "proxmox_insecure_skip_tls_verify" {
  type        = bool
  description = "Skip Proxmox TLS verification for internal/self-signed endpoints"
  default     = true
}

variable "proxmox_node" {
  type        = string
  description = "Proxmox node that builds the template"
  default     = "crocus"
}

variable "template_vmid" {
  type        = number
  description = "VMID reserved for the generated template"
  default     = 9100
}

variable "template_name" {
  type        = string
  description = "Generated Proxmox template name"
  default     = "template-debian12-acacia-dev"
}

variable "template_hostname" {
  type        = string
  description = "Hostname used during install; clones should override hostname"
  default     = "debian-acacia-template"
}

variable "iso_file" {
  type        = string
  description = "ISO already uploaded to Proxmox storage"
  default     = "local:iso/debian-13.4.0-amd64-netinst.iso"
}

variable "iso_checksum" {
  type        = string
  description = "ISO checksum. Use sha256:<hash> when pinned; none is accepted for local trusted ISO."
  default     = "none"
}

variable "storage_pool" {
  type        = string
  description = "Proxmox storage pool for the template disk"
  default     = "local-zfs"
}

variable "bridge" {
  type        = string
  description = "Proxmox network bridge"
  default     = "vmbr0"
}

variable "disk_size" {
  type        = string
  description = "Template disk size"
  default     = "40G"
}

variable "cores" {
  type        = number
  description = "Template CPU cores"
  default     = 4
}

variable "memory" {
  type        = number
  description = "Template memory in MiB"
  default     = 8192
}

variable "ssh_username" {
  type        = string
  description = "Temporary installer/provisioning SSH user"
  default     = "ops"
}

variable "ssh_password" {
  type        = string
  description = "Temporary installer/provisioning SSH password. Override via PKR_VAR_ssh_password."
  sensitive   = true
  default     = "Acacia2026"
}
