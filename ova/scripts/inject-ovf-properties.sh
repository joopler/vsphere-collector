#!/usr/bin/env bash
# Post-process the Packer/VirtualBox-exported OVA to add a vSphere vApp property
# panel: the customer-facing fields (vCenter URL, read-only service account,
# Joopler token) that vSphere shows in "Customize template" and delivers to the
# guest as guestinfo. Adds a ProductSection + sets the guestInfo transport, then
# recomputes the manifest and repackages the OVA (OVF descriptor first in the tar).
#
# Note: OVF descriptors vary slightly by VirtualBox version, so this is the step
# most likely to need a small tweak on the first real build. It is idempotent and
# leaves a .bak of the original descriptor.
set -euo pipefail

OUT_DIR="${1:-build}"
VM_NAME="${2:-joopler-vsphere-collector}"
OVA="${OUT_DIR}/${VM_NAME}.ova"

[ -f "$OVA" ] || { echo "OVA not found: $OVA" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
tar -xf "$OVA" -C "$WORK"

OVF="$(find "$WORK" -maxdepth 1 -name '*.ovf' | head -1)"
MF="$(find "$WORK" -maxdepth 1 -name '*.mf' | head -1)"
[ -n "$OVF" ] || { echo "no .ovf inside $OVA" >&2; exit 1; }
cp "$OVF" "${OVF}.bak"

python3 - "$OVF" <<'PY'
import sys, xml.etree.ElementTree as ET

OVF_NS = "http://schemas.dmtf.org/ovf/envelope/1"
ET.register_namespace("ovf", OVF_NS)
def q(tag): return f"{{{OVF_NS}}}{tag}"

# The customer-configurable properties. (key, type, default, password?, label, description)
PROPS = [
    ("guestinfo.joopler.api_url", "string", "https://api.joopler.com", False, "Joopler API URL", "Leave as default unless self-hosting."),
    ("guestinfo.joopler.token", "string", "", True, "Joopler collector token", "The jpc_ token from Integrations > VMware."),
    ("guestinfo.joopler.vcenter", "string", "", False, "Joopler vCenter name", "The vCenter identifier as named in Joopler."),
    ("guestinfo.joopler.vcenter_url", "string", "", False, "vCenter URL", "e.g. https://vcenter.corp.example.com"),
    ("guestinfo.joopler.vcenter_user", "string", "", False, "vCenter read-only user", "A read-only service account (e.g. svc-joopler@vsphere.local)."),
    ("guestinfo.joopler.vcenter_password", "string", "", True, "vCenter password", "Password for the read-only service account."),
    ("guestinfo.joopler.vcenter_insecure", "boolean", "false", False, "Skip TLS verification", "Set true only for a self-signed vCenter certificate."),
]

tree = ET.parse(sys.argv[1])
root = tree.getroot()
vs = root.find(q("VirtualSystem"))
if vs is None:
    print("ERROR: no VirtualSystem in OVF", file=sys.stderr); sys.exit(1)

# 1) Deliver properties to the guest via VMware Tools (guestinfo transport).
vhw = vs.find(q("VirtualHardwareSection"))
if vhw is not None:
    vhw.set(q("transport"), "com.vmware.guestInfo")

# 2) Remove any existing ProductSection so re-runs are idempotent.
for ps in vs.findall(q("ProductSection")):
    vs.remove(ps)

ps = ET.Element(q("ProductSection"))
info = ET.SubElement(ps, q("Info")); info.text = "Joopler collector configuration"
prod = ET.SubElement(ps, q("Product")); prod.text = "Joopler vSphere Collector"
vendor = ET.SubElement(ps, q("Vendor")); vendor.text = "Joopler"
for key, typ, default, secret, label, desc in PROPS:
    p = ET.SubElement(ps, q("Property"))
    p.set(q("key"), key)
    p.set(q("type"), typ)
    p.set(q("userConfigurable"), "true")
    if default != "":
        p.set(q("value"), default)
    if secret:
        p.set(q("password"), "true")
    lab = ET.SubElement(p, q("Label")); lab.text = label
    d = ET.SubElement(p, q("Description")); d.text = desc

# ProductSection must sit inside VirtualSystem, before VirtualHardwareSection is fine.
vs.insert(0, ps)
tree.write(sys.argv[1], xml_declaration=True, encoding="UTF-8")
print("injected vApp properties")
PY

# Recompute the manifest entry for the modified OVF (keep the disk's entry).
if [ -n "$MF" ]; then
  OVF_BASE="$(basename "$OVF")"
  NEW_SHA="$(sha256sum "$OVF" | awk '{print $1}')"
  # Manifest lines look like: SHA256(file)= <hash>
  grep -v "($OVF_BASE)" "$MF" > "${MF}.new" || true
  echo "SHA256(${OVF_BASE})= ${NEW_SHA}" >> "${MF}.new"
  mv "${MF}.new" "$MF"
fi

# Repackage: the OVF descriptor MUST be the first entry in the OVA tar.
rm -f "${OVF}.bak"
( cd "$WORK"
  FILES=("$(basename "$OVF")")
  for f in *.vmdk *.mf; do [ -e "$f" ] && FILES+=("$f"); done
  tar -cf "$OLDPWD/${OVA}" "${FILES[@]}"
)
echo "repackaged $OVA with vApp properties"
