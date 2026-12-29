#!/usr/bin/env bash
#
# qlogic_fc_diag.sh - Read-only QLogic Fibre Channel HBA diagnostics
# Supports common Oracle Linux / RHEL-family systems.
#
# This script does not reset counters, rescan SCSI, change multipath,
# or modify host configuration.
#
set -u
export LC_ALL=C
umask 077

HOSTNAME_FQDN="$(hostname -f 2>/dev/null || hostname 2>/dev/null || echo unknown)"
STAMP="$(date '+%Y%m%d_%H%M%S' 2>/dev/null || echo unknown)"
OUT="${1:-qlogic_fc_diag_${HOSTNAME_FQDN}_${STAMP}.txt}"

have() { command -v "$1" >/dev/null 2>&1; }
section() { printf '\n\n===== %s =====\n' "$*"; }
run() {
    printf '\n$'
    printf ' %q' "$@"
    printf '\n'
    "$@" 2>&1 || printf '[command returned non-zero: %s]\n' "$?"
}
read_file() {
    local f="$1"
    if [[ -r "$f" ]]; then
        printf '%s: ' "$f"
        tr '\n' ' ' < "$f" 2>/dev/null
        printf '\n'
    fi
}

{
    section "Collection metadata"
    printf 'Host: %s\nDate: %s\nKernel: %s\n' "$HOSTNAME_FQDN" "$(date -Is 2>/dev/null || date)" "$(uname -r)"
    printf 'User: %s\n' "$(id)"
    printf 'Script: qlogic_fc_diag.sh (read-only)\n'

    section "Operating system"
    if [[ -r /etc/os-release ]]; then cat /etc/os-release; fi
    run uname -a
    if have rpm; then run rpm -q kernel kernel-uek 2>/dev/null; fi

    section "QLogic / Marvell PCI devices"
    if have lspci; then
        run lspci -nnk
        printf '\nQLogic/Marvell controller matches:\n'
        lspci -nnk 2>/dev/null | grep -i -A4 -B1 -E 'QLogic|Marvell|Fibre Channel' || true
    else
        echo "lspci not installed"
    fi

    section "FC host adapters (/sys/class/fc_host)"
    if [[ -d /sys/class/fc_host ]]; then
        for h in /sys/class/fc_host/host*; do
            [[ -e "$h" ]] || continue
            echo
            echo "--- $(basename "$h") ---"
            for attr in port_name node_name port_id port_type port_state speed supported_speeds symbolic_name fabric_name; do
                read_file "$h/$attr"
            done
            if [[ -e "/sys/class/scsi_host/$(basename "$h")/proc_name" ]]; then
                read_file "/sys/class/scsi_host/$(basename "$h")/proc_name"
            fi
        done
    else
        echo "No /sys/class/fc_host directory found"
    fi

    section "FC and SCSI host statistics"
    for base in /sys/class/fc_host/host* /sys/class/scsi_host/host*; do
        [[ -d "$base/statistics" ]] || continue
        echo
        echo "--- $base/statistics ---"
        for f in "$base"/statistics/*; do
            [[ -r "$f" ]] || continue
            printf '%-34s %s\n' "$(basename "$f")" "$(cat "$f" 2>/dev/null)"
        done
    done

    section "QLogic driver and firmware information"
    if have modinfo; then
        run modinfo qla2xxx
    else
        echo "modinfo not installed"
    fi
    if have lsmod; then run lsmod; fi
    if have systool; then
        run systool -c fc_host -v
    else
        echo "systool not installed (optional: install sysfsutils)"
    fi

    section "SCSI devices and paths"
    if have lsscsi; then run lsscsi -t -g; else echo "lsscsi not installed"; fi
    if have lsblk; then run lsblk -o NAME,KNAME,TYPE,SIZE,FSTYPE,MOUNTPOINT,MODEL,SERIAL; fi

    section "Device Mapper Multipath"
    if have multipath; then run multipath -ll; else echo "multipath command not installed"; fi
    if have multipathd; then run multipathd show status; fi

    section "Recent kernel messages related to FC / QLogic / SCSI"
    if have journalctl; then
        journalctl -k --no-pager -n 300 2>/dev/null | grep -iE 'qla2xxx|scsi|fibre|fc |rport|abort|timeout|reset|link down|link up|I/O error|offline|FPIN|DID_' | tail -n 250 || true
    elif have dmesg; then
        dmesg 2>/dev/null | grep -iE 'qla2xxx|scsi|fibre|fc |rport|abort|timeout|reset|link down|link up|I/O error|offline|FPIN|DID_' | tail -n 250 || true
    fi

    section "Relevant kernel tunables"
    for f in /sys/module/qla2xxx/parameters/*; do
        [[ -r "$f" && -f "$f" ]] || continue
        printf '%s=' "$f"
        cat "$f" 2>/dev/null
    done

    section "Collection completed"
    echo "Output file: $OUT"
    echo "No counters were reset and no host configuration was changed."
} > "$OUT" 2>&1

chmod 600 "$OUT" 2>/dev/null || true
printf 'Diagnostic report written to: %s\n' "$OUT"
