#!/usr/bin/env bash
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
  echo "Re-running with sudo so module unload/load and temporary modprobe blocks work."
  exec sudo TEST_MODULE="${TEST_MODULE:-}" "$0" "$@"
fi

WORKDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_MODULE="${TEST_MODULE:-}"
BLOCK_FILE="/etc/modprobe.d/zz-codex-temp-block-apple-ncm-test.conf"
LOG_FILTER='usb 2-3|usb 2-4|05ac|1902|cdc_ncm|Apple NCM|disconnect|new SuperSpeed|reset SuperSpeed|enx22424faf|usb0|usb1|renamed|bind\(\) failure|usbnet|cdc_mbim'
MODE="${1:-full}"

cleanup() {
  rm -f "$BLOCK_FILE"
  modprobe -r cdc_mbim 2>/dev/null || true
  modprobe -r cdc_ncm 2>/dev/null || true
}
trap cleanup EXIT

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

watch_kernel() {
  local label="$1"
  local seconds="$2"
  local start
  start="$(date '+%Y-%m-%d %H:%M:%S')"
  echo
  echo "watch_label=$label"
  echo "watch_start=$start"
  echo "Watching for ${seconds}s. Do not touch the cable during this watch."
  local remaining="$seconds"
  while (( remaining > 0 )); do
    printf '  %s: %ss remaining\n' "$label" "$remaining"
    sleep 10
    remaining=$((remaining - 10))
  done

  echo
  echo "== $label: USB/NCM events =="
  journalctl -k --since "$start" --no-pager | grep -Ei "$LOG_FILTER" || true

  echo
  echo "== $label: modules =="
  lsmod | grep -E 'cdc_ncm|cdc_mbim|cdc_ether|usbnet' || true

  echo
  echo "== $label: current links =="
  ip -br link | grep -E 'usb0|usb1|enx22424faf' || true
  ip -br addr | grep -E 'usb0|usb1|enx22424faf|10\.77' || true
}

block_auto_ncm() {
  cat > "$BLOCK_FILE" <<'EOF'
blacklist cdc_ncm
blacklist cdc_mbim
install cdc_ncm /bin/false
install cdc_mbim /bin/false
EOF
}

run_raw_phase() {
  pause "PHASE 0: UNPLUG the USB-C cable from the PC or Mac now."
  wait_absent

  echo
  echo "Blocking automatic cdc_ncm/cdc_mbim module loading for raw-device test."
  block_auto_ncm

  modprobe -r cdc_mbim 2>/dev/null || true
  modprobe -r cdc_ncm 2>/dev/null || true

  echo
  echo "Module state before raw test:"
  lsmod | grep -E 'cdc_ncm|cdc_mbim|cdc_ether|usbnet' || true

  pause "PHASE 1 RAW USB TEST: REPLUG the USB-C cable now."
  wait_present
  watch_kernel "RAW-NO-CDC-NCM" 60
}

run_driver_phase() {
  if [[ -z "$TEST_MODULE" ]]; then
    echo "ERROR: set TEST_MODULE=/absolute/path/to/module.ko for driver mode."
    exit 2
  fi
  if [[ ! -f "$TEST_MODULE" ]]; then
    echo "ERROR: missing test module: $TEST_MODULE"
    exit 1
  fi

  pause "PHASE 2 DRIVER TEST: UNPLUG the USB-C cable now."
  wait_absent

  echo
  echo "Blocking automatic cdc_mbim/cdc_ncm modalias loading during driver test."
  echo "The patched cdc_ncm module will still be loaded explicitly by insmod."
  block_auto_ncm

  modprobe -r cdc_mbim 2>/dev/null || true
  modprobe -r cdc_ncm 2>/dev/null || true
  modprobe -r cdc_wdm 2>/dev/null || true
  modprobe usbnet
  modprobe cdc_ether

  echo "Loading explicit test module:"
  echo "$TEST_MODULE"
  insmod "$TEST_MODULE"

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

  pause "PHASE 2 DRIVER TEST: REPLUG the USB-C cable now."
  wait_present
  watch_kernel "PATCHED-DRIVER:$(basename "$TEST_MODULE")" 60
}

echo "This test is interactive and cable-state driven."
echo "Do not assign IP addresses during this test."
echo "Modes:"
echo "  full   - raw USB test, then optional patched driver test"
echo "  raw    - raw USB test only"
echo "  driver - patched driver test only, requires TEST_MODULE"

case "$MODE" in
  full)
    run_raw_phase
    echo
    read -r -p "Run patched driver test now? Type yes to continue: " answer
    case "${answer,,}" in
      yes|y) run_driver_phase ;;
      *) echo "Stopping after raw USB test."; exit 0 ;;
    esac
    ;;
  raw)
    run_raw_phase
    ;;
  driver)
    run_driver_phase
    ;;
  *)
    echo "Usage: $0 [full|raw|driver]"
    exit 2
    ;;
esac

echo
echo "Test complete. Temporary modprobe block removed by cleanup trap."
