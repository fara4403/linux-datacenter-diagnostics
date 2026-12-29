#!/usr/bin/env bash
#
# qlogic_abort_rca.sh
# Read-only QLogic qla2xxx / Fibre Channel SCSI abort investigation.
#
# Usage:
#   sudo bash qlogic_abort_rca.sh [output-file] [journal-hours]
#
# Optional tools: lspci, lsscsi, multipath, multipathd, journalctl.
# No HBA reset, SCSI rescan, counter reset, sysfs write, or multipath change.
#
set -u
export LC_ALL=C
umask 077

HOST="$(hostname -f 2>/dev/null || hostname 2>/dev/null || echo unknown)"
STAMP="$(date '+%Y%m%d_%H%M%S' 2>/dev/null || echo unknown)"
OUT="${1:-qlogic_abort_rca_${HOST}_${STAMP}.txt}"
HOURS="${2:-24}"
case "$HOURS" in ''|*[!0-9]*) echo "journal-hours must be a positive integer" >&2; exit 2 ;; esac
if [ "$HOURS" -lt 1 ]; then echo "journal-hours must be >= 1" >&2; exit 2; fi

have() { command -v "$1" >/dev/null 2>&1; }
section() { printf '\n\n================================================================\n%s\n================================================================\n' "$*"; }
cmd() {
    printf '\n$'
    printf ' %q' "$@"
    printf '\n'
    "$@" 2>&1
    rc=$?
    [ "$rc" -eq 0 ] || printf '[exit status: %s]\n' "$rc"
    return 0
}
attr() {
    f="$1"
    [ -r "$f" ] || return 0
    printf '%-32s %s\n' "${f##*/}" "$(tr '\n' ' ' < "$f" 2>/dev/null)"
}
safe_grep() {
    pattern="$1"
    shift
    grep -iE "$pattern" "$@" 2>/dev/null || true
}

{
section "EXECUTIVE SUMMARY / COLLECTION SCOPE"
printf 'Host: %s\nTimestamp: %s\nKernel: %s\n' "$HOST" "$(date -Is 2>/dev/null || date)" "$(uname -r)"
printf 'Effective identity: '; id
printf 'Journal lookback: %s hours\n' "$HOURS"
printf 'Output: %s\n' "$OUT"
printf 'Mode: READ ONLY. No reset/rescan/configuration changes are performed.\n'
if [ "$(id -u)" -ne 0 ]; then
  echo "WARNING: not running as root; some logs and device attributes may be inaccessible."
fi

section "OS / KERNEL / BOOT"
[ ! -r /etc/os-release ] || cat /etc/os-release
cmd uname -a
cmd uptime
if have rpm; then
  cmd rpm -q kernel kernel-uek kernel-core 2>/dev/null
  cmd rpm -q qla2xxx-firmware firmware-qlogic 2>/dev/null
fi
if have grubby; then cmd grubby --default-kernel; fi
if [ -r /proc/cmdline ]; then printf 'cmdline: '; cat /proc/cmdline; fi

section "QLOGIC PCI ADAPTERS / DRIVER BINDING"
if have lspci; then
  safe_grep 'QLogic|Marvell|Fibre Channel' <(lspci -Dnnk) -B2 -A5
  echo
  for bdf in $(lspci -D 2>/dev/null | awk 'BEGIN{IGNORECASE=1} /QLogic|Marvell/ {print $1}'); do
    echo "--- PCI $bdf ---"
    lspci -s "$bdf" -vv 2>&1
  done
else
  echo "lspci unavailable"
fi
if have modinfo; then
  cmd modinfo qla2xxx
  cmd modinfo qla2xxx | grep -iE '^(version|srcversion|vermagic|firmware):' || true
fi
if have lsmod; then cmd lsmod; fi

section "FC HOST INVENTORY / HBA IDENTITY"
for h in /sys/class/fc_host/host*; do
  [ -e "$h" ] || continue
  echo
  echo "--- ${h##*/} ---"
  for a in port_name node_name port_id port_type port_state speed supported_speeds symbolic_name fabric_name; do attr "$h/$a"; done
  for a in model_name model_desc vendor_description serial_num fw_version optrom_version; do attr "/sys/class/scsi_host/${h##*/}/$a"; done
  attr "/sys/class/scsi_host/${h##*/}/proc_name"
done

section "FC REMOTE PORTS (TARGET / FABRIC VISIBILITY)"
for r in /sys/class/fc_remote_ports/rport-*; do
  [ -e "$r" ] || continue
  echo
  echo "--- ${r##*/} ---"
  for a in port_name node_name port_id roles port_state; do attr "$r/$a"; done
  for a in fast_io_fail_tmo dev_loss_tmo; do attr "$r/$a"; done
done

section "SCSI DEVICE INVENTORY / PER-DEVICE TIMEOUTS"
for d in /sys/class/scsi_device/*; do
  [ -e "$d" ] || continue
  echo
  echo "--- ${d##*/} ---"
  for a in state timeout queue_depth vendor model rev type; do attr "$d/device/$a"; done
  if [ -e "$d/device/block" ]; then
    for b in "$d"/device/block/*; do [ -e "$b" ] && echo "block device: ${b##*/}"; done
  fi
done
if have lsscsi; then cmd lsscsi -t -g; else echo "lsscsi unavailable"; fi
if have lsblk; then cmd lsblk -o NAME,KNAME,HCTL,TYPE,SIZE,STATE,ROTA,MODEL,SERIAL,MOUNTPOINT; fi

section "FC / SCSI HOST COUNTERS (CURRENT SNAPSHOT)"
for h in /sys/class/fc_host/host* /sys/class/scsi_host/host*; do
  [ -d "$h/statistics" ] || continue
  echo
  echo "--- $h/statistics ---"
  for f in "$h"/statistics/*; do
    [ -r "$f" ] || continue
    printf '%-34s %s\n' "${f##*/}" "$(cat "$f" 2>/dev/null)"
  done
done
echo "Note: these are current cumulative counters, not historical deltas."

section "MULTIPATH VIEW"
if have multipath; then cmd multipath -ll; else echo "multipath unavailable"; fi
if have multipathd; then
  cmd multipathd show status
  cmd multipathd show maps
  cmd multipathd show paths
fi

section "KERNEL LOG EVENTS - LAST ${HOURS} HOURS"
PAT='qla2xxx|scsi|abort|abort command|abort_isp|ISP abort|mailbox|timeout|timed out|DID_TIME_OUT|DID_ERROR|DID_BUS_BUSY|DID_TRANSPORT_DISRUPTED|hostbyte|driverbyte|task management|task abort|reset|link down|link up|LOOP DOWN|rport|FPIN|RSCN|I/O error|blk_update_request|Buffer I/O|rejecting I/O|offline|PCIe Bus Error|AER|firmware'
if have journalctl; then
  journalctl -k --since "$HOURS hours ago" --no-pager -o short-iso 2>&1 | grep -iE "$PAT" || true
elif have dmesg; then
  echo "journalctl unavailable; dmesg is a ring buffer and may not cover the requested period."
  dmesg -T 2>&1 | grep -iE "$PAT" || true
else
  echo "Neither journalctl nor dmesg is available."
fi

section "ABORT / TIMEOUT EVENT COUNTS IN AVAILABLE KERNEL LOG"
if have journalctl; then
  LOG="$(journalctl -k --since "$HOURS hours ago" --no-pager -o cat 2>/dev/null || true)"
else
  LOG="$(dmesg 2>/dev/null || true)"
fi
printf 'Abort-related lines: '
printf '%s\n' "$LOG" | grep -iEc 'abort command|aborting command|abort_isp|ISP abort|task abort' || true
printf 'Timeout-related lines: '
printf '%s\n' "$LOG" | grep -iEc 'timed out|timeout|DID_TIME_OUT' || true
printf 'Link / remote-port events: '
printf '%s\n' "$LOG" | grep -iEc 'link down|link up|LOOP DOWN|rport.*(delete|block|online)|FPIN|RSCN' || true
printf 'PCI / adapter disconnect events: '
printf '%s\n' "$LOG" | grep -iEc 'PCI/Register disconnect|PCIe Bus Error|AER|adapter.*(reset|failed|offline)' || true
unset LOG

section "QLOGIC MODULE PARAMETERS"
for f in /sys/module/qla2xxx/parameters/*; do
  [ -f "$f" ] && [ -r "$f" ] || continue
  printf '%-48s %s\n' "$f" "$(cat "$f" 2>/dev/null)"
done

section "RECENT BOOT / CRASH CONTEXT"
if have journalctl; then
  cmd journalctl --list-boots --no-pager
  cmd journalctl -k -b --no-pager -n 120
fi
for f in /sys/fs/pstore/*; do
  [ -r "$f" ] || continue
  echo "--- $f ---"
  head -c 8192 "$f" 2>/dev/null
  echo
done

section "INITIAL RCA GUIDANCE (CORRELATE, DO NOT ASSUME)"
cat <<'GUIDE'
1. SCSI command timeout followed by a successful qla2xxx abort:
   investigate the original I/O latency/stall. The abort is recovery, not
   necessarily the initiating fault.
2. Abort command failure or abort wait expiration:
   correlate with qla2xxx mailbox/firmware messages, target/remote-port state,
   FC link events, PCIe/AER errors, and other commands on the same HBA.
3. ISP abort / adapter reset / PCI-register disconnect:
   investigate adapter/PCIe/driver/firmware health and vendor support data.
4. Link down, remote-port loss, FPIN or repeated RSCN near the event:
   correlate with switch port logs, optics, fabric congestion/errors,
   zoning/target availability, and array front-end port logs.
5. Errors isolated to one target/LUN while other paths remain healthy:
   prioritize target port, LUN, array workload and path-specific fabric checks.
6. Errors across many targets on one HBA:
   prioritize HBA, PCIe slot, driver/firmware and shared fabric path.
7. No matching kernel event does not prove the path is healthy; logs may have
   rotated, rate-limited, or been collected after the event.
GUIDE

section "COLLECTION COMPLETED"
echo "Report: $OUT"
echo "Read-only collection completed. Validate findings against switch and array timestamps."
} > "$OUT" 2>&1

chmod 600 "$OUT" 2>/dev/null || true
printf 'Diagnostic report written to: %s\n' "$OUT"
