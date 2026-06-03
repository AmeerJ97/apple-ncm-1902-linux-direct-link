#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${OUT_DIR:-/tmp/usb-ncm-direct-link-monitor-$(date +%Y%m%d-%H%M%S)}"
INTERVAL="${INTERVAL:-1}"
USB_IFACE_PATTERN="${USB_IFACE_PATTERN:-enx22424faf|usb0|usb1}"
MAC_IP="${MAC_IP:-10.77.0.2}"
LOG_FILTER="${LOG_FILTER:-usb 2-3|usb 2-4|05ac|1902|cdc_ncm|cdc_mbim|cdc_ether|usbnet|Apple NCM|disconnect|new SuperSpeed|reset SuperSpeed|enx22424faf|usb0|usb1|renamed|carrier|Bluetooth|kdeconnect|NetworkManager}"

mkdir -p "$OUT_DIR"

ts() {
  date '+%Y-%m-%dT%H:%M:%S.%N%z'
}

run_cmd() {
  local label="$1"
  shift
  {
    printf '===== %s %s =====\n' "$(ts)" "$label"
    "$@" 2>&1 || true
    printf '\n'
  } >> "$OUT_DIR/snapshots.log"
}

cleanup() {
  local status=$?
  printf '%s stopping monitor status=%s\n' "$(ts)" "$status" | tee -a "$OUT_DIR/monitor.log"
  jobs -pr | xargs -r kill 2>/dev/null || true
  wait 2>/dev/null || true
  exit "$status"
}
trap cleanup INT TERM EXIT

cat > "$OUT_DIR/README.txt" <<EOF
PC link-state monitor
start_time=$(ts)
interval_seconds=$INTERVAL
usb_iface_pattern=$USB_IFACE_PATTERN
mac_ip=$MAC_IP

Purpose:
Capture timestamped PC-side state while Mac-side Codex runs its matching
monitor. This script is observational. It does not load drivers, assign IPs,
change routes, unload modules, or modify modprobe state.

Primary files:
- monitor.log: operator-visible timeline.
- snapshots.log: periodic full snapshots.
- kernel-events.log: filtered kernel/journal event stream.
- udev-events.log: USB/net udev event stream.
- tcpdump-<iface>.log: packet metadata only, when tcpdump is available and
  sudo/root permissions allow capture.
EOF

printf '%s output_dir=%s\n' "$(ts)" "$OUT_DIR" | tee -a "$OUT_DIR/monitor.log"
printf '%s pid=%s\n' "$(ts)" "$$" | tee -a "$OUT_DIR/monitor.log"
printf '%s Press Ctrl-C to stop.\n' "$(ts)" | tee -a "$OUT_DIR/monitor.log"

journalctl -k -f --no-pager 2>/dev/null \
  | grep --line-buffered -Ei "$LOG_FILTER" \
  >> "$OUT_DIR/kernel-events.log" &

udevadm monitor --kernel --udev --subsystem-match=usb --subsystem-match=net \
  >> "$OUT_DIR/udev-events.log" 2>&1 &

if command -v bluetoothctl >/dev/null 2>&1; then
  bluetoothctl --monitor >> "$OUT_DIR/bluetooth-monitor.log" 2>&1 &
fi

tcpdump_started=0
if command -v tcpdump >/dev/null 2>&1; then
  for iface in $(ip -br link | awk -v pat="$USB_IFACE_PATTERN" '$1 ~ pat {print $1}'); do
    tcpdump -i "$iface" -ttttt -n -e -vv -s 128 \
      >> "$OUT_DIR/tcpdump-$iface.log" 2>&1 &
    tcpdump_started=1
  done
fi
printf '%s tcpdump_started=%s\n' "$(ts)" "$tcpdump_started" | tee -a "$OUT_DIR/monitor.log"

while true; do
  printf '%s sample\n' "$(ts)" | tee -a "$OUT_DIR/monitor.log"

  run_cmd "date" date '+%Y-%m-%dT%H:%M:%S.%N%z'
  run_cmd "ip -br link" ip -br link
  run_cmd "ip -br addr" ip -br addr
  run_cmd "ip route get $MAC_IP" ip route get "$MAC_IP"
  run_cmd "ip neigh" ip neigh
  run_cmd "ip -s link matching usb/mac iface" sh -c "for i in \$(ip -br link | awk '/$USB_IFACE_PATTERN/ {print \$1}'); do ip -s link show dev \"\$i\"; done"
  run_cmd "lsusb apple" sh -c "lsusb | grep -E '05ac:1902|Apple' || true"
  run_cmd "apple usb sysfs" sh -c 'for p in /sys/bus/usb/devices/*; do if [ -r "$p/idVendor" ] && [ -r "$p/idProduct" ] && [ "$(cat "$p/idVendor")" = "05ac" ] && [ "$(cat "$p/idProduct")" = "1902" ]; then echo "device=$(basename "$p")"; for f in product manufacturer serial speed busnum devnum devpath bNumInterfaces; do printf "%s=" "$f"; cat "$p/$f" 2>/dev/null || true; done; for i in "$p":*; do [ -d "$i" ] || continue; echo "iface=$(basename "$i")"; for f in bInterfaceNumber bInterfaceClass bInterfaceSubClass bInterfaceProtocol interface; do printf "  %s=" "$f"; cat "$i/$f" 2>/dev/null || true; done; printf "  driver="; basename "$(readlink -f "$i/driver" 2>/dev/null)" 2>/dev/null || echo "(none)"; done; fi; done'
  run_cmd "modules" sh -c "lsmod | grep -E 'cdc_ncm|cdc_mbim|cdc_wdm|cdc_ether|usbnet|apple_mfi|bluetooth|btusb' || true"
  run_cmd "network manager" sh -c "nmcli device status 2>/dev/null || true"
  run_cmd "bluetooth" sh -c "bluetoothctl show 2>/dev/null; bluetoothctl devices Connected 2>/dev/null || true"
  run_cmd "kdeconnect" sh -c "kdeconnect-cli --list-devices --id-only 2>/dev/null | while read -r id; do kdeconnect-cli --device \"\$id\" --status 2>/dev/null || true; done"

  sleep "$INTERVAL"
done
