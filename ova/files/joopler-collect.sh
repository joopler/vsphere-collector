#!/usr/bin/env bash
# Render the collector config from the vSphere vApp properties (delivered as
# guestinfo keys by open-vm-tools) and run the collector container once. Invoked
# by joopler-collector.service on a daily timer, so editing vApp options in
# vSphere is picked up on the next run - no rebuild.
set -euo pipefail

# COLLECTOR_IMAGE is baked in at build time.
# shellcheck disable=SC1091
source /etc/joopler/image.env

get() { vmware-rpctool "info-get guestinfo.$1" 2>/dev/null | tr -d '\r' || true; }

API_URL="$(get joopler.api_url)"
[ -z "$API_URL" ] && API_URL="https://api.joopler.com"
TOKEN="$(get joopler.token)"
JVCENTER="$(get joopler.vcenter)"
VC_URL="$(get joopler.vcenter_url)"
VC_USER="$(get joopler.vcenter_user)"
VC_PASS="$(get joopler.vcenter_password)"
VC_INSECURE="$(get joopler.vcenter_insecure)"
[ -z "$VC_INSECURE" ] && VC_INSECURE="false"

if [ -z "$TOKEN" ] || [ -z "$VC_URL" ] || [ -z "$VC_USER" ]; then
  echo "joopler-collector: not configured yet (set vApp properties in vSphere). Skipping run." >&2
  exit 0
fi

umask 077
mkdir -p /etc/joopler
cat > /etc/joopler/collector.env <<EOF
JOOPLER_API_URL=$API_URL
JOOPLER_TOKEN=$TOKEN
JOOPLER_VCENTER=$JVCENTER
VCENTER_URL=$VC_URL
VCENTER_USER=$VC_USER
VCENTER_PASSWORD=$VC_PASS
VCENTER_INSECURE=$VC_INSECURE
EOF
chmod 600 /etc/joopler/collector.env

docker pull "$COLLECTOR_IMAGE" || true
exec docker run --rm --env-file /etc/joopler/collector.env "$COLLECTOR_IMAGE"
