# Joopler vSphere collector OVA appliance

A prebuilt VM appliance so a customer can run the collector with no Docker or source
checkout: import one `.ova` into vSphere, fill a few fields (vCenter URL, a read-only
service account, a Joopler token), and it collects on a daily schedule.

It wraps the same published image the container path uses
(`ghcr.io/joopler/vsphere-collector`) in a minimal Ubuntu VM, configured entirely
from vSphere **vApp properties** (delivered to the guest as guestinfo via VMware
Tools). No SSH or console login is needed in normal use.

## Status

**Two build paths (automated CI + local), not yet run.** The build is fully written
but has not been executed or validated. Two gates remain, both external to the code:
1. The CI workflow (`.github/workflows/collector-ova.yml`) needs **GitHub Actions
   enabled/billed** on the repo to run (it was spending-limited when this landed).
2. The **real-vCenter end-to-end validation** is deferred until a test vCenter
   exists. Do not publish the OVA to customers until one build has run against a
   real vCenter. (The container image remains the working self-serve path meanwhile.)

Because it is untested here, expect the **first** build to need a small iteration
(disk sizing / OVF acceptance in vSphere).

## Automated build (recommended)

`.github/workflows/collector-ova.yml` builds the OVA on a standard GitHub Ubuntu
runner - **no hypervisor, no VM boot** - so builds are one action, not a manual
laptop chore:

- **On demand:** Actions -> "Build collector OVA" -> Run workflow (optionally pass a
  specific `collector_image`).
- **On release:** push a `collector-ova-v1.2.3` tag; the OVA is attached to the release.

It runs `build-ova.sh`, which customizes Ubuntu's official cloud image with
`libguestfs` (`virt-customize`) instead of booting an installer - that is what lets
it run on an ordinary runner. The `.ova` is uploaded as a build artifact.

To run the same build anywhere (a Linux box or your own CI):

```
sudo apt-get install -y qemu-utils libguestfs-tools cloud-guest-utils
cd services/collector-agent/ova
sudo LIBGUESTFS_BACKEND=direct COLLECTOR_IMAGE=ghcr.io/joopler/vsphere-collector:latest bash build-ova.sh
# -> build/joopler-vsphere-collector.ova
```

### What the build does
- `build-ova.sh` - downloads the Ubuntu cloud image, `virt-customize`s in Docker +
  open-vm-tools + our run script + systemd timer, bakes the collector image into
  `/etc/joopler/image.env`, converts to a stream-optimized VMDK, fills
  `templates/collector.ovf.tmpl` (the vApp property panel + guestInfo transport),
  and tars the OVA.
- `files/joopler-collect.sh` - on each timer fire, reads the vApp properties from
  guestinfo, writes `/etc/joopler/collector.env`, and runs the collector container
  once. Editing the vApp options in vSphere is picked up on the next run - no rebuild.

## Local build alternative (Packer + VirtualBox)

For building on a workstation with VirtualBox instead of CI, `joopler-collector.pkr.hcl`
boots and installs a VM the traditional way (needs VirtualBox + admin, and conflicts
with Hyper-V if that is enabled). `scripts/inject-ovf-properties.sh` adds the vApp
panel to Packer's exported OVF. Prefer the automated path above; this is a fallback.

## Deploy (customer, in vSphere)

1. **Hosts and Clusters -> Deploy OVF Template**, select `joopler-vsphere-collector.ova`.
2. On **Customize template**, fill:
   - **Joopler collector token** - the `jpc_` token from Joopler > Integrations > VMware.
   - **vCenter URL** - e.g. `https://vcenter.corp.example.com`.
   - **vCenter read-only user** + **password** - a read-only service account (the
     same one the `vmware` Terraform module creates).
   - **Skip TLS verification** - only for a self-signed vCenter cert.
   - **Joopler API URL** / **Joopler vCenter name** - defaults are fine for SaaS.
3. Power on. The collector runs a few minutes after boot, then daily.

## Config fields (vApp properties -> collector env)

| vApp property | Collector env | Notes |
| --- | --- | --- |
| `joopler.api_url` | `JOOPLER_API_URL` | default `https://api.joopler.com` |
| `joopler.token` | `JOOPLER_TOKEN` | secret |
| `joopler.vcenter` | `JOOPLER_VCENTER` | vCenter name as in Joopler |
| `joopler.vcenter_url` | `VCENTER_URL` | |
| `joopler.vcenter_user` | `VCENTER_USER` | read-only |
| `joopler.vcenter_password` | `VCENTER_PASSWORD` | secret |
| `joopler.vcenter_insecure` | `VCENTER_INSECURE` | boolean |

## Troubleshooting (during bring-up)

- SSH in with the build creds only if you rebuild with them retained; check
  `journalctl -u joopler-collector` and `systemctl list-timers`.
- `vmware-rpctool "info-get guestinfo.joopler.token"` should echo the value vSphere
  injected; if empty, the guestInfo transport did not attach (see the inject script).
