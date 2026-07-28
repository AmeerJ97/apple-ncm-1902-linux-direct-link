#!/usr/bin/env bash
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
  echo "Re-running with sudo so module load and temporary modprobe blocks work."
  exec sudo TEST_MODULE="${TEST_MODULE:-}" "$0" "$@"
fi

if [[ -z "${TEST_MODULE:-}" ]]; then
  echo "ERROR: set TEST_MODULE=/absolute/path/to/module.ko"
  exit 2
fi
if [[ ! -f "$TEST_MODULE" ]]; then
  echo "ERROR: missing test module: $TEST_MODULE"
  exit 1
fi

BLOCK_FILE="/etc/modprobe.d/zz-usb-ncm-temp-block-apple-ncm-traffic-test.conf"
LOG_FILTER='usb 2-3|usb 2-4|05ac|1902|cdc_ncm|Apple NCM|disconnect|new SuperSpeed|reset SuperSpeed|enx22424faf|usb0|usb1|renamed|bind\(\) failure|carrier|usbnet|cdc_mbim'
PC_IP="${PC_IP:-10.77.0.1/24}"
MAC_IP="${MAC_IP:-10.77.0.2}"
MODULE_LOADED=0

cleanup_block_only() {
  if [[ "${KEEP_BLOCK_FILE:-0}" != "1" && "$MODULE_LOADED" != "1" ]]; then
    rm -f "$BLOCK_FILE"
  else
    echo "Keeping temporary modprobe block in place: $BLOCK_FILE"
  fi
}
trap cleanup_block_only EXIT

pause() {
  local msg="$1"
  echo
  echo "================================================================"
  echo "$msg"
  echo "================================================================"
  read -r -p "Press Enter when done: " _
}

wait_absent() {
  echo "Waiting for Apple 05ac:1902 to disappear from USB..."
  for _ in $(seq 1 30); do
    if ! lsusb -d 05ac:1902 >/dev/null 2>&1; then
      echo "Confirmed: Apple 05ac:1902 is absent."
      return 0
    fi
    sleep 1
  done
  echo "WARNING: Apple 05ac:1902 still appears after 30s."
  lsusb | grep -E '05ac:1902|Apple' || true
}

wait_present() {
  echo "Waiting for Apple 05ac:1902 to appear on USB..."
  for _ in $(seq 1 30); do
    if lsusb -d 05ac:1902 >/dev/null 2>&1; then
      echo "Confirmed: Apple 05ac:1902 is present."
      lsusb | grep -E '05ac:1902|Apple' || true
      return 0
    fi
    sleep 1
  done
  echo "ERROR: Apple 05ac:1902 did not appear after 30s."
  exit 1
}

detect_iface() {
  ip -br link | awk '/enx22424faf9235/ {print $1; found=1; exit} /usb0/ {fallback=$1} END {if (!found && fallback) print fallback}'
}

wait_iface() {
  echo "Waiting for stable Apple NCM interface name..." >&2
  for _ in $(seq 1 15); do
    if ip -br link show dev enx22424faf9235 >/dev/null 2>&1; then
      echo "Confirmed: stable interface name is enx22424faf9235." >&2
      echo "enx22424faf9235"
      return 0
    fi
    if ip -br link show dev usb0 >/dev/null 2>&1; then
      echo "Saw transient usb0; waiting for udev rename before assigning IP." >&2
    fi
    sleep 1
  done

  local fallback
  fallback="$(detect_iface)"
  if [[ -n "$fallback" ]]; then
    echo "WARNING: stable enx22424faf9235 name did not appear; using $fallback." >&2
    echo "$fallback"
    return 0
  fi
  return 1
}

echo "This test loads the explicit TEST_MODULE, assigns ${PC_IP}, and pings ${MAC_IP}."
echo "It does not unload cdc_ncm at exit unless you type UNLOAD at the final prompt."
echo "Do not run any other IP assignment commands during this test."

pause "PHASE 0: UNPLUG the USB-C cable now."
wait_absent

echo
echo "Blocking automatic cdc_mbim/cdc_ncm modalias loading during traffic test."
cat > "$BLOCK_FILE" <<'EOF'
blacklist cdc_ncm
blacklist cdc_mbim
install cdc_ncm /bin/false
install cdc_mbim /bin/false
EOF

modprobe -r cdc_mbim 2>/dev/null || true
modprobe -r cdc_ncm 2>/dev/null || true
modprobe -r cdc_wdm 2>/dev/null || true
modprobe usbnet
modprobe cdc_ether

echo
echo "Loading explicit test module:"
echo "$TEST_MODULE"
insmod "$TEST_MODULE"
MODULE_LOADED=1

echo
echo "Module state after insmod:"
lsmod | grep -E 'cdc_ncm|cdc_mbim|cdc_ether|usbnet' || true
if ! grep -q '^cdc_ether ' /proc/modules; then
  echo "ERROR: cdc_ether dependency is not loaded; test cannot continue."
  exit 1
fi
if grep -q '^cdc_mbim ' /proc/modules; then
  echo "ERROR: cdc_mbim is loaded before cable plug; test is contaminated."
  exit 1
fi

pause "PHASE 1: REPLUG the USB-C cable now."
wait_present

IFACE="$(wait_iface)"
if [[ -z "$IFACE" ]]; then
  echo "ERROR: no Apple NCM interface found."
  ip -br link | grep -E 'usb0|usb1|enx22424faf' || true
  exit 1
fi

echo
echo "IFACE=$IFACE"
ip -br link show dev "$IFACE"

echo
echo "Assigning PC address ${PC_IP} to $IFACE."
ip addr flush dev "$IFACE"
ip addr add "$PC_IP" dev "$IFACE"
ip link set "$IFACE" up

echo
echo "== address and route =="
ip -br addr show dev "$IFACE"
ip route get "$MAC_IP" || true

START="$(date '+%Y-%m-%d %H:%M:%S')"
echo
echo "ping_start=$START"
ping -c 4 -I "$IFACE" "$MAC_IP" || true

echo
echo "== kernel events during ping =="
journalctl -k --since "$START" --no-pager | grep -Ei "$LOG_FILTER" || true

echo
echo "== counters =="
ip -s link show dev "$IFACE" || true

echo
echo "== neighbors =="
ip neigh show dev "$IFACE" || true

echo
echo "== final direct link state =="
ip -br link | grep -E 'usb0|usb1|enx22424faf' || true
ip -br addr | grep -E 'usb0|usb1|enx22424faf|10\.77' || true
ip route get "$MAC_IP" || true
lsusb | grep -E '05ac:1902|Apple' || true
lsmod | grep -E 'cdc_ncm|cdc_mbim|cdc_wdm|cdc_ether|usbnet' || true

echo
read -r -p "Type UNLOAD to unload cdc_ncm now, or press Enter to leave it loaded for inspection: " answer
if [[ "$answer" == "UNLOAD" ]]; then
  modprobe -r cdc_mbim 2>/dev/null || true
  modprobe -r cdc_ncm 2>/dev/null || true
  MODULE_LOADED=0
  KEEP_BLOCK_FILE=0
  rm -f "$BLOCK_FILE"
  echo "Unloaded cdc_ncm/cdc_mbim."
else
  KEEP_BLOCK_FILE=1
  echo "Leaving loaded. Keeping temporary modprobe block in place:"
  echo "$BLOCK_FILE"
  echo "Remove it manually after unloading the test module."
fi
