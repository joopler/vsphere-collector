# Packer build for the Joopler vSphere collector OVA appliance.
#
# Produces a minimal Ubuntu VM that runs the published collector container on a
# daily schedule, configured entirely from vSphere vApp properties (vCenter URL,
# a read-only service account, and a Joopler collector token) - so a customer
# imports one .ova, fills a few fields, and it starts collecting. No source, no
# Docker knowledge required.
#
# Builds with the virtualbox-iso builder so it needs only VirtualBox + Packer on
# the build host (NOT a vCenter). The vApp property panel is added to the exported
# OVF by scripts/inject-ovf-properties.sh (a post-processor step below).
#
# Build:  packer init . && packer build .
# See README.md. The real-vCenter end-to-end validation is a separate step.

packer {
  required_plugins {
    virtualbox = {
      version = ">= 1.1.1"
      source  = "github.com/hashicorp/virtualbox"
    }
  }
}

variable "collector_image" {
  type        = string
  default     = "ghcr.io/joopler/vsphere-collector:latest"
  description = "Published collector image the appliance runs."
}

variable "iso_url" {
  type        = string
  default     = "https://releases.ubuntu.com/24.04/ubuntu-24.04.1-live-server-amd64.iso"
  description = "Ubuntu Server ISO. Bump to the current point release as needed."
}

variable "iso_checksum" {
  type        = string
  default     = "file:https://releases.ubuntu.com/24.04/SHA256SUMS"
  description = "Packer fetches SHA256SUMS and matches by ISO filename, so no manual pin."
}

variable "output_directory" {
  type    = string
  default = "build"
}

source "virtualbox-iso" "collector" {
  vm_name              = "joopler-vsphere-collector"
  guest_os_type        = "Ubuntu_64"
  iso_url              = var.iso_url
  iso_checksum         = var.iso_checksum
  cpus                 = 1
  memory               = 1024
  disk_size            = 10240
  headless             = true
  guest_additions_mode = "disable"
  output_directory     = var.output_directory
  format               = "ova"

  # Serve the Ubuntu autoinstall config to the installer.
  http_directory = "http"
  boot_wait      = "5s"
  boot_command = [
    "c<wait>",
    "linux /casper/vmlinuz autoinstall 'ds=nocloud-net;s=http://{{ .HTTPIP }}:{{ .HTTPPort }}/' ---<enter><wait>",
    "initrd /casper/initrd<enter><wait>",
    "boot<enter>",
  ]

  ssh_username     = "joopler"
  ssh_password     = "joopler"
  ssh_timeout      = "40m"
  shutdown_command = "echo 'joopler' | sudo -S shutdown -P now"

  # Appliance metadata surfaced in vSphere.
  export_opts = [
    "--manifest",
    "--vsys", "0",
    "--product", "Joopler vSphere Collector",
    "--producturl", "https://joopler.com",
    "--vendor", "Joopler",
    "--vendorurl", "https://joopler.com",
    "--version", "1.0.0",
    "--description", "Read-only collector that posts ESXi/vCenter hardening evidence to Joopler.",
  ]
}

build {
  sources = ["source.virtualbox-iso.collector"]

  # Upload the systemd units + first-boot config renderer.
  provisioner "file" {
    source      = "files/"
    destination = "/tmp/joopler-ova/"
  }

  provisioner "shell" {
    execute_command  = "echo 'joopler' | sudo -S env {{ .Vars }} bash '{{ .Path }}'"
    environment_vars = ["COLLECTOR_IMAGE=${var.collector_image}"]
    script           = "scripts/provision.sh"
  }

  # Add the vApp property panel (vCenter URL / service account / token) to the
  # exported OVF so vSphere prompts for them at deploy time.
  post-processor "shell-local" {
    inline = ["bash scripts/inject-ovf-properties.sh '${var.output_directory}' 'joopler-vsphere-collector'"]
  }
}
