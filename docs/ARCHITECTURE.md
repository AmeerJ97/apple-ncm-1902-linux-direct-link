# Architecture

## Goal

Create a reliable direct USB-C network path between a Linux PC and a Mac that
exposes Apple USB CDC-NCM, then use that link for file transfer and Mac-side
inference services.

## System Model

```text
Linux PC
  xHCI USB host controller
  patched or replacement Apple-NCM Linux driver
  static IP on direct USB interface

USB-C cable
  USB 3.2 10 Gb/s observed

Mac
  Apple 05ac:1902 USB CDC-NCM device personality
  macOS USB network interface
  static IP on direct USB interface
```

## Driver Status — snapshot of 2026-06-03 (SUPERSEDED)

> The section below is preserved as a dated snapshot of what was believed on
> 2026-06-03, when the resets were still unexplained and carrier timing was the
> leading hypothesis. **That hypothesis was later killed.** The resets were
> caused by USB3 Link Power Management, not carrier logic — see
> [RESULTS_20260724_stable-link.md](RESULTS_20260724_stable-link.md) for the
> current picture and [DRIVER_STATUS.md](DRIVER_STATUS.md) for what is
> reproducible today. Do not read the next four paragraphs as current state.

Raw USB is stable without Linux NCM binding. A patched NCM driver that forces
carrier on causes USB device reset. A carrier-off variant binds one Apple NCM
interface and remains stable for a 60-second watch, but leaves the interface in
`NO-CARRIER`. With `NO-CARRIER`, Linux accepts the direct route but drops TX
locally before frames reach USB.

A carrier-on-open variant is the first traffic-producing path. It can bring
`enx22424faf9235` up with `LOWER_UP`, permit TX, resolve the Mac neighbor at
`22:42:4f:af:92:ca`, and pass ICMP to `10.77.0.2`. It is not repeatably stable.
The dual-side monitor run on 2026-06-03 showed a real traffic window followed
by USB disconnect/re-enumeration on the PC and Mac route fallback from `en3`
to `en5`.

Upstream Linux has now accepted an Apple Mac USB-C CDC-NCM quirk for product
ID `05ac:1905`. That patch maps exact Mac interface numbers to the existing
`apple_private_interface_info` path and does not introduce custom carrier
timing. This system observes product ID `05ac:1902`, so the next driver
artifact should be an upstream-shaped `05ac:1902` adaptation, not another
carrier-on-open timing tweak.

Fault surface already narrowed:

- not raw USB enumeration,
- not `cdc_mbim`,
- not second-interface binding,
- not basic patched bind when carrier is left off,
- not static IP route selection.

Remaining candidate trigger points:

- mismatch between the local custom Apple NCM path and upstream's
  `apple_private_interface_info` path,
- whether only interface 0 or both interface 0 and interface 2 should bind for
  this `05ac:1902` Mac,
- NetworkManager or kernel behavior triggered by carrier-up,
- IPv6 link-local/DAD or DHCP traffic after carrier-up,
- Mac-side reaction to receiving host traffic on the NCM link,
- physical/port events on the Mac side, observed as `Port-USB-C@1` changes in
  the Mac unified log.

## Design Direction

Use small driver variants to isolate one behavior at a time. Each variant must
have one clear hypothesis and one coordinated dual-side monitor run.

Candidate variants:

1. Apple `05ac:1902` interface 0 only, no generic fallback. Result: still reset
   when carrier is forced on.
2. Same as 1, but do not force carrier on. Result: stable 60s, interface remains
   `NO-CARRIER`.
3. Keep carrier off, assign static IP, and test whether Linux can emit ARP/ping
   or whether no-carrier blocks traffic completely. Result: route is correct,
   but Linux drops TX locally while carrier is down.
4. Carrier-on-open. Result: passed traffic once, then failed repeatability with
   USB disconnect/re-enumeration.
5. Run simultaneous PC/Mac timestamped monitors so re-enumeration can be
   correlated against Mac USB-NCM, the Mac's other USB-C Ethernet adapter,
   Bluetooth/KDE Connect, and LAN route changes.
   Result: PC and Mac both observed USB-NCM disappearing/reappearing on the
   direct interface. The useful traffic window was real, but unstable.
6. Avoid assigning IP while the interface still has the transient `usb0` name.
   Wait for the stable `enx22424faf9235` name before `ip addr add` and
   `ip link set up`. Result: script fixed, but this is not enough to explain
   USB re-enumeration.
7. Build an upstream-shaped `apple_private_interface_info` module variant for
   observed product ID `05ac:1902`, first interface 0 only, then interface 0
   plus 2 if needed.

## Non-Goals

- Do not route traffic through the LAN/router path for the direct-link goal.
- Do not use symlink share workarounds.
- Do not bulk-copy staging share contents into `/srv/networkshare`.
