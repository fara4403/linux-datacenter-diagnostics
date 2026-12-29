# Linux Datacenter Diagnostics

Read-only diagnostic utilities for Linux systems in enterprise datacenter environments.

## Current tool

### QLogic Fibre Channel HBA diagnostics

`scripts/qlogic_fc_diag.sh` collects OS/kernel and PCI details, FC adapter WWPN/WWNN and link state, FC/SCSI sysfs statistics, QLogic `qla2xxx` module metadata and parameters, SCSI and multipath views, and relevant recent kernel messages.

## Usage

Run as root for the broadest read access:

```bash
chmod 750 scripts/qlogic_fc_diag.sh
sudo ./scripts/qlogic_fc_diag.sh
```

Optionally provide an output filename:

```bash
sudo ./scripts/qlogic_fc_diag.sh /var/tmp/fc-diagnostics.txt
```

## Optional tools

- `lspci` (`pciutils`)
- `modinfo` (`kmod`)
- `lsscsi`
- `multipath` / `multipathd` (`device-mapper-multipath`)
- `systool` (`sysfsutils`)

Missing optional tools are reported and their sections are skipped where applicable.

## Safety

This is a collection-only utility. It does **not** reset HBA/FC statistics, reset links or adapters, rescan SCSI hosts or LUNs, change multipath configuration, or modify driver parameters or system configuration.

Review output before sharing it externally: reports can contain hostnames, WWPNs, WWNNs, device identifiers, and storage topology.

## Compatibility

Intended for common Oracle Linux and RHEL-family systems using the Linux `qla2xxx` driver. Available sysfs attributes and command output vary by kernel, driver, HBA generation, and distribution. Missing counters do not necessarily indicate a fault.
