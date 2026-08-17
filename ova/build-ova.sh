#!/usr/bin/env bash
# Build the Joopler collector OVA from Ubuntu's official cloud image using
# libguestfs (virt-customize) - NO hypervisor and NO VM boot, so it runs on any
# standard Linux CI runner (this is the automated path; see .github/workflows/
# collector-ova.yml). The Packer template in this directory is a local-VM
# alternative for building on a workstation with VirtualBox.
#
# Requires: qemu-utils (qemu-img) + libguestfs-tools (virt-customize). On a
# GitHub Ubuntu runner: apt-get install -y qemu-utils libguestfs-tools, and run
# with LIBGUESTFS_BACKEND=direct (set below).
set -euxo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
COLLECTOR_IMAGE="${COLLECTOR_IMAGE:-ghcr.io/joopler/vsphere-collector:latest}"
UBUNTU_IMG_URL="${UBUNTU_IMG_URL:-https://cloud-images.ubuntu.com/releases/24.04/release/ubuntu-24.04-server-cloudimg-amd64.img}"
OUT="${OUT:-${HERE}/build}"
NAME="joopler-vsphere-collector"

export LIBGUESTFS_BACKEND=direct

mkdir -p "$OUT"
cd "$OUT"

# 1) Ubuntu cloud image = a ready root filesystem (no install to boot).
[ -f base.img ] || curl -fsSL "$UBUNTU_IMG_URL" -o base.img
cp -f base.img "${NAME}.raw"
qemu-img resize "${NAME}.raw" 10G

# 2) Customize in place: Docker + open-vm-tools + our run script and timer.
virt-customize -a "${NAME}.raw" \
  --install docker.io,open-vm-tools,ca-certificates \
  --mkdir /etc/joopler \
  --write "/etc/joopler/image.env:COLLECTOR_IMAGE=${COLLECTOR_IMAGE}" \
  --chmod "0600:/etc/joopler/image.env" \
  --copy-in "${HERE}/files/joopler-collect.sh:/usr/local/sbin" \
  --copy-in "${HERE}/files/joopler-collector.service:/etc/systemd/system" \
  --copy-in "${HERE}/files/joopler-collector.timer:/etc/systemd/system" \
  --chmod "0755:/usr/local/sbin/joopler-collect.sh" \
  --run-command "systemctl enable docker joopler-collector.timer open-vm-tools" \
  --run-command "growpart /dev/sda 1 || true" \
  --truncate /etc/machine-id \
  --delete '/etc/ssh/ssh_host_*' \
  --run-command "cloud-init clean --logs || true"

# 3) Stream-optimized VMDK is the disk format vSphere OVAs use.
qemu-img convert -O vmdk -o subformat=streamOptimized "${NAME}.raw" "${NAME}-disk1.vmdk"

# 4) Fill the OVF descriptor with the real disk sizes.
VMDK_SIZE="$(stat -c%s "${NAME}-disk1.vmdk")"
CAPACITY="$(qemu-img info --output=json "${NAME}.raw" | python3 -c 'import json,sys;print(json.load(sys.stdin)["virtual-size"])')"
POPULATED="$(qemu-img info --output=json "${NAME}-disk1.vmdk" | python3 -c 'import json,sys;print(json.load(sys.stdin)["actual-size"])')"
sed -e "s|@VMDK_FILE@|${NAME}-disk1.vmdk|" \
    -e "s|@VMDK_SIZE@|${VMDK_SIZE}|" \
    -e "s|@DISK_CAPACITY@|${CAPACITY}|" \
    -e "s|@POPULATED_SIZE@|${POPULATED}|" \
    "${HERE}/templates/collector.ovf.tmpl" > "${NAME}.ovf"

# 5) Manifest (OVF + disk) then package. The OVF MUST be first in the OVA tar.
{
  printf 'SHA256(%s)= %s\n' "${NAME}.ovf" "$(sha256sum "${NAME}.ovf" | awk '{print $1}')"
  printf 'SHA256(%s)= %s\n' "${NAME}-disk1.vmdk" "$(sha256sum "${NAME}-disk1.vmdk" | awk '{print $1}')"
} > "${NAME}.mf"

tar -cf "${NAME}.ova" "${NAME}.ovf" "${NAME}-disk1.vmdk" "${NAME}.mf"
echo "Built ${OUT}/${NAME}.ova (image=${COLLECTOR_IMAGE})"
