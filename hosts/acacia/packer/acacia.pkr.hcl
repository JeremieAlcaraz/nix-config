packer {
  required_plugins {
    proxmox = {
      version = ">= 1.2.1"
      source  = "github.com/hashicorp/proxmox"
    }
  }
}

locals {
  template_description = "Debian cloud template for acacia dev VM. Built declaratively by Packer from nix-config. Includes DHCP, SSH, qemu-guest-agent and Tailscale tooling."
}

source "proxmox-clone" "debian_acacia" {
  proxmox_url              = var.proxmox_url
  username                 = var.proxmox_api_token_id
  token                    = var.proxmox_api_token_secret
  insecure_skip_tls_verify = var.proxmox_insecure_skip_tls_verify

  node                 = var.proxmox_node
  vm_id                = var.template_vmid
  vm_name              = var.template_name
  template_name        = var.template_name
  template_description = local.template_description

  clone_vm        = var.source_template
  full_clone      = true
  os              = "l26"
  machine         = "q35"
  bios            = "seabios"
  qemu_agent      = true
  scsi_controller = "virtio-scsi-single"

  cores  = var.cores
  memory = var.memory

  disks {
    type         = "scsi"
    storage_pool = var.storage_pool
    disk_size    = var.disk_size
    format       = "raw"
    io_thread    = true
  }

  network_adapters {
    model  = "virtio"
    bridge = var.bridge
  }

  cloud_init              = true
  cloud_init_storage_pool = var.storage_pool

  ssh_username            = var.ssh_username
  ssh_password            = var.ssh_password
  ssh_timeout             = "5m"
  pause_before_connecting = "20s"
}

build {
  name    = "acacia-debian-template"
  sources = ["source.proxmox-clone.debian_acacia"]

  provisioner "shell" {
    inline = [
      "set -euxo pipefail",
      "sudo apt-get update",
      "sudo DEBIAN_FRONTEND=noninteractive apt-get install -y qemu-guest-agent openssh-server sudo curl ca-certificates ifupdown isc-dhcp-client",
      "curl -fsSL https://tailscale.com/install.sh | sudo sh",
      "sudo systemctl enable qemu-guest-agent ssh tailscaled serial-getty@ttyS0.service networking",
      "sudo mkdir -p /etc/ssh/sshd_config.d",
      "printf '%s\n' 'PasswordAuthentication yes' 'PermitRootLogin no' 'UsePAM yes' | sudo tee /etc/ssh/sshd_config.d/99-j12z-template.conf",
      "sudo sshd -t",
      "sudo truncate -s 0 /etc/machine-id",
      "sudo rm -f /var/lib/dbus/machine-id",
      "sudo ln -sf /etc/machine-id /var/lib/dbus/machine-id",
      "sudo apt-get clean",
      "sudo rm -rf /tmp/* /var/tmp/* /var/log/*.log /var/log/journal/* || true",
      "sudo sync"
    ]
  }
}
