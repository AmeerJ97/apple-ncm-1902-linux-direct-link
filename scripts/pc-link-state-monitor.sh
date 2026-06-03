#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${OUT_DIR:-/tmp/usb-ncm-direct-link-monitor-$(date +%Y%m%d-%H%M%S)}"
INTERVAL="${INTERVAL:-1}"
USB_IFACE_PATTERN="${USB_IFACE_PATTERN:-enx22424faf|usb0|usb1}"
MAC_IP="${MAC_IP:-10.77.0.2}"
LOG_FILTER="${LOG_FILTER:-usb 2-3|usb 2-4|05ac|1902|cdc_ncm|cdc_mbim|cdc_ether|usbnet|Apple NCM|disconnect|new SuperSpeed|reset SuperSpeed|enx22424faf|usb0|usb1|renamed|carrier|Bluetooth|kdeconnect|NetworkManager}"

mkdir -p "$OUT_DIR"

if [[ -t 1 && "${NO_COLOR:-0}" != "1" ]]; then
  RED=$'\033[31m'
  GREEN=$'\033[32m'
  YELLOW=$'\033[33m'
  BLUE=$'\033[34m'
  DIM=$'\033[2m'
  RESET=$'\033[0m'
else
  RED=""
  GREEN=""
  YELLOW=""
  BLUE=""
  DIM=""
  RESET=""
fi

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

apple_usb_summary() {
  local found=0
  for p in /sys/bus/usb/devices/*; do
    if [[ -r "$p/idVendor" && -r "$p/idProduct" ]] &&
      [[ "$(cat "$p/idVendor")" = "05ac" ]] &&
      [[ "$(cat "$p/idProduct")" = "1902" ]]; then
      found=1
      printf '%s speed=%s devnum=%s path=%s' \
        "$(basename "$p")" \
        "$(cat "$p/speed" 2>/dev/null || printf '?')" \
        "$(cat "$p/devnum" 2>/dev/null || printf '?')" \
        "$(cat "$p/devpath" 2>/dev/null || printf '?')"
      return 0
    fi
  done
  if [[ "$found" = 0 ]]; then
    printf 'absent'
  fi
}

direct_iface_summary() {
  local iface
  iface="$(ip -br link | awk -v pat="$USB_IFACE_PATTERN" '$1 ~ pat {print $1; exit}')"
  if [[ -z "$iface" ]]; then
    printf 'none'
    return 0
  fi
  local link addr neigh
  link="$(ip -br link show dev "$iface" 2>/dev/null | tr -s ' ')"
  addr="$(ip -br addr show dev "$iface" 2>/dev/null | tr -s ' ')"
  neigh="$(ip neigh show dev "$iface" 2>/dev/null | awk -v ip="$MAC_IP" '$1 == ip {print; found=1} END {if (!found) print "no-neighbor"}')"
  printf '%s | %s | neigh=%s' "$link" "$addr" "$neigh"
}

route_summary() {
  ip route get "$MAC_IP" 2>/dev/null | head -1 || printf 'no-route'
}

module_summary() {
  local ncm mbim
  ncm="$(grep -q '^cdc_ncm ' /proc/modules && printf loaded || printf absent)"
  mbim="$(grep -q '^cdc_mbim ' /proc/modules && printf loaded || printf absent)"
  printf 'cdc_ncm=%s cdc_mbim=%s' "$ncm" "$mbim"
}

kde_summary() {
  if ! command -v kdeconnect-cli >/dev/null 2>&1; then
    printf 'unavailable'
    return 0
  fi
  local count
  count="$(kdeconnect-cli --list-devices --id-only 2>/dev/null | wc -l)"
  printf 'devices=%s' "$count"
}

bluetooth_summary() {
  if ! command -v bluetoothctl >/dev/null 2>&1; then
    printf 'unavailable'
    return 0
  fi
  local count
  count="$(bluetoothctl devices Connected 2>/dev/null | wc -l)"
  printf 'connected=%s' "$count"
}

last_kernel_event() {
  if [[ -s "$OUT_DIR/kernel-events.log" ]]; then
    tail -n 1 "$OUT_DIR/kernel-events.log"
  else
    printf 'none'
  fi
}

live_summary() {
  local usb iface route modules kde bt last color state
  usb="$(apple_usb_summary)"
  iface="$(direct_iface_summary)"
  route="$(route_summary)"
  modules="$(module_summary)"
  kde="$(kde_summary)"
  bt="$(bluetooth_summary)"
  last="$(last_kernel_event)"

  color="$YELLOW"
  state="CHECK"
  if [[ "$usb" == "absent" ]]; then
    color="$RED"
    state="NO_USB"
  elif [[ "$iface" == "none" ]]; then
    color="$YELLOW"
    state="NO_IFACE"
  elif [[ "$iface" == *"10.77.0.1"* && "$route" == *" dev "* && "$route" == *"$MAC_IP"* && "$route" != *"enp3s0"* ]]; then
    color="$GREEN"
    state="DIRECT_READY"
  fi

  {
    printf '%s%s %-12s%s usb=%s\n' "$color" "$(ts)" "$state" "$RESET" "$usb"
    printf '  iface: %s\n' "$iface"
    printf '  route: %s\n' "$route"
    printf '  mods : %s | kde=%s | bluetooth=%s\n' "$modules" "$kde" "$bt"
    printf '  last : %s%s%s\n' "$DIM" "$last" "$RESET"
  } | tee -a "$OUT_DIR/live-summary.log"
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
  live_summary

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
