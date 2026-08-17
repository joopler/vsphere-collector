#!/usr/bin/env bash
# Provision the appliance during the Packer build: install the run script + systemd
# units, bake in the collector image, pre-pull it, and clean build-only state.
set -euxo pipefail

: "${COLLECTOR_IMAGE:?COLLECTOR_IMAGE must be set}"

# docker.io + open-vm-tools were installed by the autoinstall; make sure Docker
# starts on boot.
systemctl enable docker
systemctl enable open-vm-tools || true

install -m 0755 /tmp/joopler-ova/joopler-collect.sh /usr/local/sbin/joopler-collect.sh
install -m 0644 /tmp/joopler-ova/joopler-collector.service /etc/systemd/system/joopler-collector.service
install -m 0644 /tmp/joopler-ova/joopler-collector.timer /etc/systemd/system/joopler-collector.timer

mkdir -p /etc/joopler
echo "COLLECTOR_IMAGE=${COLLECTOR_IMAGE}" > /etc/joopler/image.env
chmod 600 /etc/joopler/image.env

# Pre-pull so the first scheduled run is fast even on a slow link (best effort).
systemctl start docker
docker pull "${COLLECTOR_IMAGE}" || true

systemctl enable joopler-collector.timer

# --- Shrink + de-identify so every deployed appliance is clean and unique ------
apt-get clean
rm -rf /var/lib/apt/lists/*
# Unique SSH host keys + machine-id are regenerated on first boot by cloud-init.
rm -f /etc/ssh/ssh_host_*
truncate -s 0 /etc/machine-id
cloud-init clean --logs || true
# Reset the appliance to re-run first-boot networking for the customer's network.
rm -rf /var/lib/cloud/instances/* || true
