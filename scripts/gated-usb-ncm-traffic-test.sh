#!/usr/bin/env bash
# Gated Apple 05ac:1902 CDC-NCM direct-link traffic + stability harness (v2).
#
# State machine (docs/NEXT_TEST_DESIGN.md), all gates hard:
#   PREPARE -> DISCONNECT_CONFIRMED -> ARM_DRIVER -> AUTHORIZE_OR_CONNECT
#   -> BIND_AND_STABILIZE -> POST_BIND_ASSERT -> CONFIGURE_DIRECT_IP
#   -> TRAFFIC_WINDOW -> HOLD_OR_TEARDOWN
#
# Security/correctness properties (address review rounds 1-3):
#   * Root artifacts live in a root-owned run dir under /run. The operator's
#     primary group can read retained evidence, while state and the staged module
#     remain root-only. Root never writes into an operator-writable directory.
#   * State file is DATA-ONLY and never sourced; teardown validates RUNID against
#     a fixed pattern and derives every path internally.
#   * SSH host key must already be verified in known_hosts; no ssh-keyscan TOFU.
#   * Separate INT/TERM handlers exit 130/143; rollback is idempotent (guarded).
#   * Kernel monitor starts BEFORE replug; post-bind baseline; only post-baseline
#     resets count as failure; full timeline preserved.
#   * Module staged root-owned; sha256 + vermagic verified before insmod.
#   * Blocks AND unloads cdc_ncm+cdc_mbim; loads exactly one artifact; asserts
#     if0 bound and cdc_mbim absent (before replug, after bind, and continuously
#     during the window); logs if2's binding (variant-dependent: if0-only / if0+if2).
#   * Mac address+route are gates; Mac pre-state captured; refuse if en3 already
#     configured; restore admin state on teardown.
#   * >=60s post-traffic stability window with fail-fast; sustained ping is a gate.
#   * Rollback reverts ONLY what this run changed; any failed gate exits nonzero.
#
# Scope: touches ONLY the 05ac:1902 USB device and the private 10.77.0.x link.
# Never your LAN/Wi-Fi interfaces, the default route, DNS, or the Mac's LAN
# interface. Set LAN_IF to have the harness snapshot (read-only) the interface
# you most want to prove it did not disturb.
#
# Usage:
#   sudo MAC_HOST=<mac-ip> MAC_USER=<mac-login> \
#        TEST_MODULE=<abs .ko> EXPECTED_SHA256=<sha256 of that .ko> \
#        bash gated-usb-ncm-traffic-test.sh
#   sudo MAC_HOST=... MAC_USER=... bash gated-usb-ncm-traffic-test.sh teardown-run <RUNID>
#
# Required : MAC_HOST, MAC_USER, TEST_MODULE, EXPECTED_SHA256
# Useful   : OP_USER (default $SUDO_USER), MAC_IF (en3), LAN_IF (safety snapshot),
#            PC_IP/MAC_IP (10.77.0.1/.2), STABILITY_SECS (60), NO_LPM (1)
#
# There is no default EXPECTED_SHA256: the module that produced the published
# stable-link result no longer exists. See docs/DRIVER_STATUS.md.

set -uo pipefail   # gates use explicit `|| fail` for predictable rollback

# ---------------- config (env-overridable) ----------------
OP_DIR="${OP_DIR:-/var/tmp/usb-ncm-direct-link}"
TEST_MODULE="${TEST_MODULE:-$OP_DIR/cdc_ncm.ko}"   # override: TEST_MODULE=/path/to/cdc_ncm.ko
# No default hash on purpose: the only module this harness ever validated no
# longer exists (see docs/DRIVER_STATUS.md). Supply the sha256 of YOUR build.
EXPECTED_SHA256="${EXPECTED_SHA256:-}"
EXPECT_VERMAGIC="${EXPECT_VERMAGIC:-$(uname -r)}"
VENDOR=05ac; PRODUCT=1902
PC_IP="${PC_IP:-10.77.0.1}"; MAC_IP="${MAC_IP:-10.77.0.2}"; PREFIX="${PREFIX:-24}"
# Mac side: MAC_HOST and MAC_USER are REQUIRED (no site-specific defaults).
MAC_HOST="${MAC_HOST:-}"; MAC_IF="${MAC_IF:-en3}"; MAC_USER="${MAC_USER:-}"
# LAN_IF is only read back for the before/after safety snapshot; it is never
# touched. Leave empty to skip that snapshot.
LAN_IF="${LAN_IF:-}"
[ -n "$MAC_HOST" ] || { echo "set MAC_HOST=<mac LAN ip/hostname reachable over ssh>"; exit 1; }
[ -n "$MAC_USER" ] || { echo "set MAC_USER=<login on the mac, with passwordless sudo>"; exit 1; }
# OP_USER is the LOCAL unprivileged operator (owns the ssh key, owns the
# evidence group). It is distinct from MAC_USER, the remote login on the Mac;
# conflating the two would require identical usernames on both hosts.
OP_USER="${OP_USER:-${SUDO_USER:-}}"
[ -n "$OP_USER" ] || { echo "set OP_USER=<local login owning the ssh key> (or invoke via sudo)"; exit 1; }
OP_HOME="$(getent passwd "$OP_USER" 2>/dev/null | cut -d: -f6)"
[ -n "$OP_HOME" ] || { echo "unknown local user OP_USER=$OP_USER"; exit 1; }
SSH_KEY="${SSH_KEY:-$OP_HOME/.ssh/id_ed25519}"
KNOWN_HOSTS="${KNOWN_HOSTS:-$OP_HOME/.ssh/known_hosts}"
STABILITY_SECS="${STABILITY_SECS:-60}"; MAX_LOSS_PCT="${MAX_LOSS_PCT:-0}"; SETTLE_SECS="${SETTLE_SECS:-12}"
GATE_TIMEOUT="${GATE_TIMEOUT:-90}"; NO_LPM="${NO_LPM:-1}"
RUNROOT=/run/usb-ncm-direct-link
RUNID_RE='^ncmgate-[0-9]{8}-[0-9]{6}-[0-9]+$'

# validate overrides before they reach remote shell / ip commands
valid_ip(){ local ip="$1" o; local IFS=.; [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1; for o in $ip; do [ "$o" -le 255 ] || return 1; done; return 0; }
case "$MAC_IF" in en[0-9]|en[0-9][0-9]) ;; *) echo "invalid MAC_IF: $MAC_IF"; exit 1;; esac
valid_ip "$PC_IP"  || { echo "invalid PC_IP: $PC_IP"; exit 1; }
valid_ip "$MAC_IP" || { echo "invalid MAC_IP: $MAC_IP"; exit 1; }
case "$PREFIX" in ''|*[!0-9]*) echo "invalid PREFIX: $PREFIX"; exit 1;; esac
{ [ "$PREFIX" -ge 1 ] && [ "$PREFIX" -le 32 ]; } || { echo "invalid PREFIX: $PREFIX"; exit 1; }
RUN_GROUP="$(id -gn "$OP_USER" 2>/dev/null)"
[ -n "$RUN_GROUP" ] || { echo "could not resolve primary group for OP_USER=$OP_USER"; exit 1; }

mac(){ sudo -u "$OP_USER" -H ssh -i "$SSH_KEY" -o BatchMode=yes \
        -o UserKnownHostsFile="$KNOWN_HOSTS" -o StrictHostKeyChecking=yes \
        -o ConnectTimeout=6 "${MAC_USER}@${MAC_HOST}" "$@"; }

# ================= teardown-run subcommand (data-only, no sourcing) =================
if [ "${1:-}" = "teardown-run" ]; then
  [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
  RID="${2:-}"
  [[ "$RID" =~ $RUNID_RE ]] || { echo "invalid RUNID"; exit 1; }
  RDIR="$RUNROOT/$RID"; SF="$RDIR/state"
  if ! [ -d "$RDIR" ] || [ "$(stat -c '%U %a' "$RDIR" 2>/dev/null)" != "root 750" ]; then
    echo "run dir not a root-owned 0750 dir: $RDIR"; exit 1
  fi
  [ -f "$SF" ] || { echo "no state file"; exit 1; }
  getk(){ local v; v=$(grep -m1 "^$1=" "$SF" | cut -d= -f2-); printf '%s' "$v"; }
  MODLOADED=$(getk MODLOADED); MACIP=$(getk MACIP); IF=$(getk IFACE)
  MAC_WASUP=$(getk MAC_WASUP)
  # derive paths internally; only trust pattern-checked scalars from state
  BLK="/etc/modprobe.d/zz-${RID}.conf"
  case "$IF" in enx[0-9a-f]*) : ;; *) IF="" ;; esac
  case "$MODLOADED" in 1) ;; *) MODLOADED=0;; esac
  case "$MACIP" in 1) ;; *) MACIP=0;; esac
  case "$MAC_WASUP" in 0) ;; *) MAC_WASUP=1;; esac
  if [ "$MACIP" = 1 ]; then
    mac "sudo ifconfig $MAC_IF inet $MAC_IP delete 2>/dev/null; [ \"$MAC_WASUP\" = 0 ] && sudo ifconfig $MAC_IF down 2>/dev/null" >/dev/null 2>&1 || true
  fi
  [ -n "$IF" ] && { ip route del "$MAC_IP/32" dev "$IF" 2>/dev/null || true; ip addr flush dev "$IF" 2>/dev/null || true; ip link set "$IF" down 2>/dev/null || true; }
  if [ "$MODLOADED" = 1 ]; then rmmod cdc_ncm 2>/dev/null || true; fi
  rm -f "$BLK"; rm -rf "$RDIR"
  echo "torn down $RID. Restore stock driver: sudo modprobe cdc_ncm"
  exit 0
fi

[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }

# ---------------- run identity / root-owned run dir ----------------
RUNID="ncmgate-$(date +%Y%m%d-%H%M%S)-$$"
# Root-owned group-readable evidence: inspectable by the operator without
# exposing the full kernel timeline to every local account.
install -d -m 0750 -o root -g "$RUN_GROUP" "$RUNROOT" || { echo "cannot create $RUNROOT"; exit 1; }
RDIR="$RUNROOT/$RUNID"
install -d -m 0750 -o root -g "$RUN_GROUP" "$RDIR" || { echo "cannot create run dir"; exit 1; }
LOG="$RDIR/log"; DMESG="$RDIR/dmesg"; STATE="$RDIR/state"; PINGF="$RDIR/ping"
STAGED="$RDIR/staged.ko"; BLOCK_FILE="/etc/modprobe.d/zz-${RUNID}.conf"

# run-state (rollback only what we changed)
S_BLOCK=0; S_MODLOADED=0; S_NM=""; S_PCIP=""; S_MACIP=0; MAC_WASUP=1
HOLD=0; ROLLING_BACK=0; IFACE=""; DEVPATH=""; DMESG_PID=""; PINGPID=""; BASELINE=""; INITIAL_DEVNUM=""; USB_BUSID=""
S_QUIRK=0; OLD_QUIRKS=""

# colors: only on an interactive terminal, and only if NO_COLOR is unset
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_R=$'\033[1;31m'; C_G=$'\033[1;32m'; C_Y=$'\033[1;33m'; C_C=$'\033[1;36m'; C_D=$'\033[2m'; C_0=$'\033[0m'
else
  C_R=''; C_G=''; C_Y=''; C_C=''; C_D=''; C_0=''
fi
exec > >(tee "$LOG") 2>&1
ts(){ date +%H:%M:%S; }
log(){ echo "${C_D}[$(ts)]${C_0} $*"; }
gate(){ echo; echo "${C_C}==== GATE: $* ====${C_0}"; }
kv(){ printf '    %s%-13s%s %s\n' "$C_D" "$1" "$C_0" "$2"; }
onoff(){ if [ "$1" = 1 ]; then printf '%s' "$2"; else printf '%s' "$3"; fi; }

# shellcheck disable=SC2317  # invoked via traps
rollback(){
  local rc=$?
  [ "$ROLLING_BACK" = 1 ] && return
  ROLLING_BACK=1
  echo; log "---- rollback (exit=$rc HOLD=$HOLD) ----"
  if [ -n "$DMESG_PID" ]; then kill "$DMESG_PID" 2>/dev/null || true; fi
  if [ -n "$PINGPID" ]; then kill "$PINGPID" 2>/dev/null || true; wait "$PINGPID" 2>/dev/null || true; fi
  # restore the global usbcore quirks param (the device keeps NO_LPM already applied)
  if [ "$S_QUIRK" = 1 ]; then printf '%s' "$OLD_QUIRKS" > /sys/module/usbcore/parameters/quirks 2>/dev/null || true; log "restored usbcore quirks param"; fi
  if [ "$HOLD" = 1 ]; then
    { echo "RUNID=$RUNID"; echo "IFACE=$IFACE"; echo "MODLOADED=$S_MODLOADED";
      echo "MACIP=$S_MACIP"; echo "MAC_WASUP=$MAC_WASUP"; } > "$STATE"
    chmod 0600 "$STATE"
    log "PASS/HOLD: module + IPs left up for inspection."
    log "Teardown later: sudo bash $0 teardown-run $RUNID"
  else
    [ "$S_MACIP" = 1 ] && { mac "sudo ifconfig $MAC_IF inet $MAC_IP delete 2>/dev/null; [ \"$MAC_WASUP\" = 0 ] && sudo ifconfig $MAC_IF down 2>/dev/null" >/dev/null 2>&1 || true; log "reverted Mac $MAC_IF (was_up=$MAC_WASUP)"; }
    if [ -n "$S_PCIP" ]; then
      ip route del "$MAC_IP/32" dev "$S_PCIP" 2>/dev/null || true
      ip addr flush dev "$S_PCIP" 2>/dev/null || true
      ip link set "$S_PCIP" down 2>/dev/null || true
      log "reverted PC $S_PCIP"
    fi
    [ -n "$S_NM" ] && { nmcli device set "$S_NM" managed yes 2>/dev/null || true; }
    [ "$S_MODLOADED" = 1 ] && { rmmod cdc_ncm 2>/dev/null || true; log "unloaded cdc_ncm (this run loaded it)"; }
    [ "$S_BLOCK" = 1 ] && { rm -f "$BLOCK_FILE"; }
    log "rollback complete. Restore stock driver: sudo modprobe cdc_ncm"
  fi
  # Evidence stays in the ROOT-OWNED run dir: made readable in place, never
  # copied into an operator-writable dir, and NEVER auto-deleted here (so a
  # failed hardware test always keeps its dmesg/ping/log). teardown-run removes it.
  chgrp "$RUN_GROUP" "$LOG" 2>/dev/null || true
  chmod 0640 "$LOG" 2>/dev/null || true
  if [ -f "$DMESG" ]; then chgrp "$RUN_GROUP" "$DMESG" 2>/dev/null || true; chmod 0640 "$DMESG" 2>/dev/null || true; fi
  if [ -f "$PINGF" ]; then chgrp "$RUN_GROUP" "$PINGF" 2>/dev/null || true; chmod 0640 "$PINGF" 2>/dev/null || true; fi
  log "evidence retained (root-owned, group-readable): $RDIR"
}
# shellcheck disable=SC2317
on_sig(){ local n="$1"; trap - EXIT INT TERM; log "signal $n received"; rollback; [ "$n" = INT ] && exit 130; exit 143; }
trap rollback EXIT
trap 'on_sig INT' INT
trap 'on_sig TERM' TERM
# shellcheck disable=SC2317
fail(){ echo; log "${C_R}FAIL:${C_0} $*"; exit 1; }

# =================== PREPARE ===================
gate "PREPARE"
log "runid=$RUNID rundir=$RDIR (root 0750 group=$RUN_GROUP)"
[ -n "$LAN_IF" ] && log "SAFETY BEFORE  $LAN_IF: $(ip -br addr show "$LAN_IF" 2>/dev/null | tr -s ' ')"
log "SAFETY BEFORE default: $(ip route 2>/dev/null | grep '^default' | tr -s ' ')"
[ -f "$TEST_MODULE" ] || fail "missing TEST_MODULE=$TEST_MODULE"
[ -n "$EXPECTED_SHA256" ] || fail "set EXPECTED_SHA256"
[ -e "$BLOCK_FILE" ] && fail "block file collision: $BLOCK_FILE"
install -m 0600 -o root -g root "$TEST_MODULE" "$STAGED" || fail "could not stage module root-owned"
got=$(sha256sum "$STAGED" | awk '{print $1}')
[ "$got" = "$EXPECTED_SHA256" ] || fail "sha256 mismatch: got=$got want=$EXPECTED_SHA256"
vm=$(modinfo "$STAGED" 2>/dev/null | awk '/^vermagic:/{print $2}')
[ "$vm" = "$EXPECT_VERMAGIC" ] || fail "vermagic $vm != running kernel $EXPECT_VERMAGIC"
log "module verified: sha256=$got vermagic=$vm"
# SSH host key must ALREADY be verified in known_hosts (no keyscan TOFU)
if ! ssh-keygen -F "$MAC_HOST" -f "$KNOWN_HOSTS" >/dev/null 2>&1; then
  echo "Mac host key for $MAC_HOST is NOT in $KNOWN_HOSTS. Current key fingerprint(s):"
  ssh-keyscan -t ed25519 "$MAC_HOST" 2>/dev/null | ssh-keygen -lf - 2>/dev/null || true
  fail "verify the fingerprint out-of-band, add it to $KNOWN_HOSTS, then rerun"
fi
mac true 2>/dev/null || fail "Mac ssh (pinned host key) failed"
mac "sudo -n true" 2>/dev/null || fail "Mac passwordless sudo unavailable"
# Mac pre-state: refuse only if en3 carries a REAL (non-link-local) inet we could
# not safely restore. macOS auto-assigns a self-assigned link-local (169.254.*)
# when this ad-hoc adapter briefly goes active; that is not config to preserve.
mac_inets=$(mac "ifconfig $MAC_IF 2>/dev/null | awk '/inet /{print \$2}'" || true)
mac_foreign=$(printf '%s\n' "$mac_inets" | grep -v '^169\.254\.' | grep -c '[0-9]')
[ "${mac_foreign:-0}" -eq 0 ] || fail "Mac $MAC_IF has a non-link-local inet ($(printf '%s' "$mac_inets" | tr '\n' ' ')); refusing (cannot safely restore)"
# capture the REAL administrative UP flag (not link 'status:', which is carrier)
mac_flags=$(mac "ifconfig $MAC_IF 2>/dev/null | sed -n '1p'" || echo "")
if printf '%s' "$mac_flags" | grep -qw UP; then MAC_WASUP=1; else MAC_WASUP=0; fi
log "Mac reachable (pinned key + sudo); $MAC_IF pre-state: no inet, admin_up=$MAC_WASUP"
log "  ($MAC_IF flags: $mac_flags)"

# =================== DISCONNECT_CONFIRMED (hard) ===================
gate "DISCONNECT_CONFIRMED"
echo "${C_Y}>>> UNPLUG the direct USB-C cable now. <<<${C_0}"
ok=0; for _ in $(seq 1 "$GATE_TIMEOUT"); do lsusb -d ${VENDOR}:${PRODUCT} >/dev/null 2>&1 || { ok=1; break; }; sleep 1; done
[ "$ok" = 1 ] || fail "05ac:1902 still present after ${GATE_TIMEOUT}s; disconnect gate NOT satisfied"
log "confirmed: 05ac:1902 absent (no prior interface state can persist)"

# =================== ARM_DRIVER ===================
gate "ARM_DRIVER"
{ echo "# $RUNID temporary controlled-test block (auto-removed on teardown)";
  echo "blacklist cdc_ncm"; echo "blacklist cdc_mbim";
  echo "install cdc_ncm /bin/false"; echo "install cdc_mbim /bin/false"; } > "$BLOCK_FILE"
S_BLOCK=1
modprobe -r cdc_mbim cdc_ncm cdc_wdm 2>/dev/null || true
# NOTE: `modprobe a b c` loads ONLY `a` and treats b/c as params. Use -a for
# multiple modules, then hard-verify each is actually present in /proc/modules
# (a silently-missing usbnet caused insmod "Unknown symbol usbnet_* (err -2)").
modprobe -a mii usbnet cdc_ether || fail "could not load usbnet deps"
for dep in mii usbnet cdc_ether; do
  grep -q "^$dep " /proc/modules || fail "dependency '$dep' not loaded after modprobe -a"
done
if grep -q '^cdc_ncm ' /proc/modules; then fail "stock cdc_ncm still loaded after -r"; fi
if grep -q '^cdc_mbim ' /proc/modules; then fail "cdc_mbim loaded before test"; fi
insmod "$STAGED" || fail "insmod failed"
S_MODLOADED=1
if ! grep -q '^cdc_ether ' /proc/modules; then fail "cdc_ether dependency missing"; fi
if grep -q '^cdc_mbim ' /proc/modules; then fail "cdc_mbim autoloaded after insmod"; fi
# NO_LPM: disable USB3 Link Power Management (U1/U2) for this device BEFORE it
# re-enumerates on replug -> pins the SuperSpeed link in U0 so LPM timing
# transitions cannot destabilize a marginal 10 Gb/s link (classic reset cause).
# The quirk is applied at enumeration; restoring the global param afterward does
# not un-apply it from the already-enumerated device.
if [ "$NO_LPM" = 1 ]; then
  OLD_QUIRKS=$(cat /sys/module/usbcore/parameters/quirks 2>/dev/null || echo "")
  newq="${VENDOR}:${PRODUCT}:k"
  [ -n "$OLD_QUIRKS" ] && newq="${OLD_QUIRKS},${VENDOR}:${PRODUCT}:k"
  if printf '%s' "$newq" > /sys/module/usbcore/parameters/quirks 2>/dev/null; then
    S_QUIRK=1; log "NO_LPM: USB3 LPM disabled for ${VENDOR}:${PRODUCT} (link pinned in U0)"
  else
    log "WARN: could not set NO_LPM quirk; continuing with LPM enabled"
  fi
fi
# start kernel monitor BEFORE replug so bind/reset races are captured
( timeout $((STABILITY_SECS+120)) dmesg -w > "$DMESG" 2>&1 ) &
DMESG_PID=$!
log "armed: custom cdc_ncm loaded; cdc_mbim absent; kernel monitor running"

# =================== AUTHORIZE_OR_CONNECT ===================
gate "AUTHORIZE_OR_CONNECT"
echo "${C_Y}>>> REPLUG the direct USB-C cable now. <<<${C_0}"
ok=0; for _ in $(seq 1 "$GATE_TIMEOUT"); do lsusb -d ${VENDOR}:${PRODUCT} >/dev/null 2>&1 && { ok=1; break; }; sleep 1; done
[ "$ok" = 1 ] || fail "05ac:1902 did not reappear within ${GATE_TIMEOUT}s"
log "confirmed: 05ac:1902 present"

# =================== SETTLE (is the link stable while IDLE, before we drive it?) ===================
gate "SETTLE (${SETTLE_SECS}s idle observation)"
sdev=""
for _ in $(seq 1 10); do
  for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    if [ "$(cat "$d/idVendor" 2>/dev/null)" = "$VENDOR" ] && [ "$(cat "$d/idProduct" 2>/dev/null)" = "$PRODUCT" ]; then sdev="$d"; break; fi
  done
  [ -n "$sdev" ] && break
  sleep 1
done
[ -n "$sdev" ] || fail "could not resolve device for settle"
sdevnum=$(cat "$sdev/devnum" 2>/dev/null)
settle_start="$(date '+%Y-%m-%d %H:%M:%S')"
log "watching idle link ${SETTLE_SECS}s (devnum=$sdevnum) — NOT bound/driven yet"
idle_ok=1
for _ in $(seq 1 "$SETTLE_SECS"); do
  if ! lsusb -d ${VENDOR}:${PRODUCT} >/dev/null 2>&1; then idle_ok=0; break; fi
  if [ "$(cat "$sdev/devnum" 2>/dev/null || echo GONE)" != "$sdevnum" ]; then idle_ok=0; break; fi
  sleep 1
done
mac_idle_resets=$(mac "sudo log show --start '$settle_start' --style compact 2>/dev/null | grep -cE 'handleUSBReset'" 2>/dev/null || echo 0)
case "$mac_idle_resets" in ''|*[!0-9]*) mac_idle_resets=0;; esac
if [ "$idle_ok" = 0 ] || [ "$mac_idle_resets" -gt 0 ]; then
  fail "link RESET while IDLE (linux_devnum_stable=$([ "$idle_ok" = 1 ] && echo yes || echo no), mac_handleUSBReset=$mac_idle_resets) -> PHYSICAL: cable/seat/port/PD, not the driver"
fi
log "idle link STABLE ${SETTLE_SECS}s (mac handleUSBReset during idle=0) -> any reset now is host-driven, not the plug"

# =================== BIND_AND_STABILIZE ===================
gate "BIND_AND_STABILIZE"
for _ in $(seq 1 15); do
  DEVPATH=""
  for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    if [ "$(cat "$d/idVendor" 2>/dev/null)" = "$VENDOR" ] && [ "$(cat "$d/idProduct" 2>/dev/null)" = "$PRODUCT" ]; then DEVPATH="$d"; break; fi
  done
  [ -n "$DEVPATH" ] && break; sleep 1
done
[ -n "$DEVPATH" ] || fail "could not resolve 05ac:1902 sysfs path"
INITIAL_DEVNUM=$(cat "$DEVPATH/devnum" 2>/dev/null)
[ -n "$INITIAL_DEVNUM" ] || fail "could not read initial devnum"
USB_BUSID=$(basename "$DEVPATH")   # e.g. "2-1"; used to scope kernel-log matches
log "resolved device: $USB_BUSID devnum=$INITIAL_DEVNUM"
# HARD: any re-enumeration (devnum change / device gone) == USB reset -> fail now
no_reset(){ local c; c=$(cat "$DEVPATH/devnum" 2>/dev/null || echo GONE); [ "$c" = "$INITIAL_DEVNUM" ] || fail "USB re-enumeration during $1 (devnum $INITIAL_DEVNUM -> $c)"; }
for _ in $(seq 1 15); do
  no_reset bind
  IFACE=""
  for n in "$DEVPATH":1.0/net/*; do [ -e "$n" ] && IFACE=$(basename "$n"); done
  case "$IFACE" in enx*) break;; esac
  sleep 1
done
case "$IFACE" in enx*) : ;; *) fail "no stable enx interface (got '${IFACE:-none}')";; esac
no_reset bind
echo on > "$DEVPATH/power/control" 2>/dev/null || true
BASELINE="$(date '+%Y-%m-%d %H:%M:%S')"   # post-bind baseline for the evidence timeline
log "bound iface=$IFACE devnum=$INITIAL_DEVNUM baseline=$BASELINE"
# ---- live link facts (what actually came up) ----
sp=$(cat "$DEVPATH/speed" 2>/dev/null); usbver=$(tr -d ' ' < "$DEVPATH/version" 2>/dev/null)
lmac=$(cat "/sys/class/net/$IFACE/address" 2>/dev/null); lmtu=$(cat "/sys/class/net/$IFACE/mtu" 2>/dev/null)
lcar=$(cat "/sys/class/net/$IFACE/carrier" 2>/dev/null)
spg=$(awk -v m="${sp:-0}" 'BEGIN{printf (m>=1000)?"%.0f Gb/s":"%s Mb/s",(m>=1000)?m/1000:m}')
echo "  ${C_C}link facts${C_0}"
kv "usb"       "$spg  (USB ${usbver:-?}, SuperSpeed grade)"
kv "iface"     "$IFACE  mac=$lmac  mtu=$lmtu"
kv "sysfs"     "$DEVPATH  devnum=$INITIAL_DEVNUM"
kv "carrier"   "$(onoff "$lcar" "${C_G}up${C_0}" "${C_R}down${C_0}")"
kv "usb3 LPM"  "$(onoff "$S_QUIRK" "${C_G}disabled — U0 pinned${C_0}" "${C_Y}default (may reset)${C_0}")"

# =================== POST_BIND_ASSERT (hard) ===================
gate "POST_BIND_ASSERT"
drv0=$(basename "$(readlink "$DEVPATH:1.0/driver" 2>/dev/null)" 2>/dev/null)
[ "$drv0" = cdc_ncm ] || fail "if0 not bound to cdc_ncm (drv='$drv0')"
drv2=$(basename "$(readlink "$DEVPATH:1.2/driver" 2>/dev/null)" 2>/dev/null)
if grep -q '^cdc_mbim ' /proc/modules; then fail "cdc_mbim present after bind"; fi
log "post-bind ok: if0=cdc_ncm if2=${drv2:-unbound} cdc_mbim=absent"

# =================== CONFIGURE_DIRECT_IP ===================
gate "CONFIGURE_DIRECT_IP"
if nmcli device set "$IFACE" managed no 2>/dev/null; then S_NM="$IFACE"; fi
ip addr flush dev "$IFACE" 2>/dev/null || true
ip addr add "$PC_IP/$PREFIX" dev "$IFACE" || fail "could not add $PC_IP to $IFACE"
S_PCIP="$IFACE"
ip link set "$IFACE" up || fail "could not bring up $IFACE"
ip route replace "$MAC_IP/32" dev "$IFACE" || fail "could not route $MAC_IP via $IFACE"
rp=$(ip route get "$MAC_IP" 2>/dev/null | awk '{print $3; exit}')
[ "$rp" = "$IFACE" ] || fail "PC route to $MAC_IP not on $IFACE (on '$rp')"
mac "sudo ifconfig $MAC_IF inet $MAC_IP netmask 255.255.255.0 up" >/dev/null 2>&1 || fail "Mac $MAC_IF config failed"
S_MACIP=1
mip=$(mac "ifconfig $MAC_IF 2>/dev/null | awk '/inet /{print \$2}'")
[ "$mip" = "$MAC_IP" ] || fail "Mac $MAC_IF did not take $MAC_IP (got '$mip')"
mrt=$(mac "route -n get $PC_IP 2>/dev/null | awk '/interface/{print \$2}'")
[ "$mrt" = "$MAC_IF" ] || fail "Mac route to $PC_IP not on $MAC_IF (on '$mrt')"
log "dual-side routes verified: PC->$MAC_IP via $IFACE ; Mac->$PC_IP via $MAC_IF"

# =================== TRAFFIC_WINDOW ===================
gate "TRAFFIC_WINDOW (+${STABILITY_SECS}s, fail-fast)"
ping -c 3 -W 2 -I "$IFACE" "$MAC_IP" || fail "initial ping failed"
log "traffic started; monitoring ${STABILITY_SECS}s (reset baseline=$BASELINE)"
ping -i 1 -w "$STABILITY_SECS" -I "$IFACE" "$MAC_IP" > "$PINGF" 2>&1 &
PINGPID=$!
start_s=$SECONDS; end_s=$((SECONDS+STABILITY_SECS))
while [ "$SECONDS" -lt "$end_s" ]; do
  t=$((SECONDS-start_s))
  lsusb -d ${VENDOR}:${PRODUCT} >/dev/null 2>&1 || fail "USB device disappeared (reset) at t=${t}s"
  no_reset "traffic t=${t}s"
  [ -e "/sys/class/net/$IFACE" ] || fail "interface $IFACE disappeared at t=${t}s"
  [ "$(cat "/sys/class/net/$IFACE/carrier" 2>/dev/null || echo 0)" = 1 ] || fail "interface $IFACE lost carrier at t=${t}s"
  rp=$(ip route get "$MAC_IP" 2>/dev/null | awk '{print $3; exit}')
  [ "$rp" = "$IFACE" ] || fail "PC route to $MAC_IP fell off $IFACE (now '$rp') at t=${t}s"
  if grep -q '^cdc_mbim ' /proc/modules; then fail "cdc_mbim autoloaded during window at t=${t}s"; fi
  # post-baseline kernel resets are a hard failure (full timeline stays in $DMESG)
  # bus id derived from the resolved sysfs node (e.g. "2-1"), not hardcoded
  if journalctl -k --since "$BASELINE" 2>/dev/null | grep -qE "usb ${USB_BUSID}.*USB disconnect|new SuperSpeed Plus Gen.*device number"; then
    fail "kernel reset/re-enumeration after baseline at t=${t}s"
  fi
  mrt=$(mac "route -n get $PC_IP 2>/dev/null | awk '/interface/{print \$2}'" 2>/dev/null)
  [ "$mrt" = "$MAC_IF" ] || fail "Mac route to $PC_IP left $MAC_IF (now '${mrt:-?}') at t=${t}s"
  log "  ${C_G}● stable${C_0} t=${C_C}${t}s${C_0} | usb=up carrier=1 pc→${MAC_IP}=$IFACE mac→${PC_IP}=$MAC_IF mbim=absent"
  sleep 3
done
wait "$PINGPID" 2>/dev/null || true
loss=$(awk -F', ' '/packet loss/{print $3}' "$PINGF" 2>/dev/null | tr -dc '0-9.')
[ -n "$loss" ] || fail "could not parse sustained ping result"
loss_int=${loss%.*}
[ "${loss_int:-100}" -le "$MAX_LOSS_PCT" ] || fail "sustained ping loss ${loss}% exceeds ${MAX_LOSS_PCT}%"

# =================== PASS / HOLD ===================
gate "PASS"
HOLD=1
log "${C_G}RESULT=PASS${C_0}  stability=${STABILITY_SECS}s  post_baseline_resets=0  sustained_ping_loss=${loss}%"
echo
echo "  ${C_G}┌──────────── DIRECT LINK UP ────────────${C_0}"
echo "  ${C_G}│${C_0}  ${C_C}${PC_IP}${C_0}  ⇄  ${C_C}${MAC_IP}${C_0}   (pc ⇄ mac)"
echo "  ${C_G}│${C_0}  ${IFACE} @ ${spg}   LPM=$(onoff "$S_QUIRK" "${C_G}off${C_0}" "${C_Y}on${C_0}")"
echo "  ${C_G}│${C_0}  held ${STABILITY_SECS}s · 0 resets · ${loss}% loss"
echo "  ${C_G}└─────────────────────────────────────────${C_0}"
[ -n "$LAN_IF" ] && log "SAFETY AFTER  $LAN_IF: $(ip -br addr show "$LAN_IF" 2>/dev/null | tr -s ' ')"
log "SAFETY AFTER default: $(ip route 2>/dev/null | grep '^default' | tr -s ' ')"
log "module LEFT LOADED for inspection. Teardown: sudo bash $0 teardown-run $RUNID"
exit 0
