# Joopler vSphere collector appliance (OVA)

Prebuilt virtual appliance for the [Joopler](https://joopler.com) vSphere
collector: import the OVA into vSphere for a turnkey, in-network collector that
reads ESXi host hardening and posts signed evidence to Joopler, no container
runtime to manage.

## Download

Grab the latest `joopler-vsphere-collector.ova` from
[**Releases**](https://github.com/joopler/vsphere-collector/releases/latest).

## What's inside

An Ubuntu-based VM that runs the public collector container
(`ghcr.io/joopler/vsphere-collector`) on a daily systemd timer. Configure it with
your vCenter URL, a read-only vCenter service account, and a Joopler collector
token (`jpc_...`) via the appliance's OVF properties.

Prefer to run the container yourself? See
[Deploy the vSphere collector](https://docs.joopler.com/docs/connectors/vmware-collector).

## Build

Built in CI (`.github/workflows/release-ova.yml`) from Ubuntu's cloud image with
libguestfs, no hypervisor. Push a `v*` tag to cut a release, or run the workflow
manually.
