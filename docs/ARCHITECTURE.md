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

## Current Driver Status

Raw USB is stable without Linux NCM binding. A patched NCM driver that forces
carrier on causes USB device reset. A carrier-off variant binds one Apple NCM
interface and remains stable for a 60-second watch, but leaves the interface in
`NO-CARRIER`. With `NO-CARRIER`, Linux accepts the direct route but drops TX
locally before frames reach USB.

A carrier-on-open variant is the first traffic-producing path. It brings
`enx22424faf9235` up with `LOWER_UP`, permits TX, resolves the Mac neighbor at
`22:42:4f:af:92:ca`, and completes a 4-packet ping to `10.77.0.2` with 0%
packet loss and no USB reset events during one controlled ping. It is not yet
validated as a repeatable or stable operating state: after one run, removing the
temporary `cdc_mbim` block coincided with re-enumeration; in a later run, the
same carrier-on-open module re-enumerated during the ping itself.

Fault surface already narrowed:

- not raw USB enumeration,
- not `cdc_mbim`,
- not second-interface binding,
- not basic patched bind when carrier is left off,
- not static IP route selection.

Remaining candidate trigger points:

- forced carrier state during bind,
- NetworkManager or kernel behavior triggered by carrier-up,
- IPv6 link-local/DAD or DHCP traffic after carrier-up,
- Mac-side reaction to receiving host traffic on the NCM link,
- explicit `netif_carrier_on()` timing.

## Design Direction

Use small driver variants to isolate one behavior at a time. Each variant must
have one clear hypothesis and a 60-second interactive cable-state test.

Candidate variants:

1. Apple `05ac:1902` interface 0 only, no generic fallback. Result: still reset
   when carrier is forced on.
2. Same as 1, but do not force carrier on. Result: stable 60s, interface remains
   `NO-CARRIER`.
3. Keep carrier off, assign static IP, and test whether Linux can emit ARP/ping
   or whether no-carrier blocks traffic completely. Result: route is correct,
   but Linux drops TX locally while carrier is down.
4. Add a controlled module parameter or debug trigger to raise carrier after
   operator confirmation, while NetworkManager is blocked from managing the
   interface. Superseded for now by carrier-on-open, which passed first traffic
   validation.
5. If later carrier-up tests reset the Mac, investigate whether Mac-side USB NCM
   service tears down when the host starts link-level traffic.
6. Run simultaneous PC/Mac timestamped monitors so re-enumeration can be
   correlated against Mac USB-NCM, the Mac's other USB-C Ethernet adapter,
   Bluetooth/KDE Connect, and LAN route changes.
   Result: PC and Mac both observed USB-NCM disappearing/reappearing on the
   direct interface. The useful traffic window was real, but unstable.
7. Avoid assigning IP while the interface still has the transient `usb0` name.
   Wait for the stable `enx22424faf9235` name before `ip addr add` and
   `ip link set up`.
8. Only after the stable-name timing fix, repeat carrier-on-open traffic and
   decide whether to continue driver timing changes or test throughput.

## Non-Goals

- Do not route traffic through the LAN/router path for the direct-link goal.
- Do not use symlink share workarounds.
- Do not bulk-copy staging share contents into `/home/networkshare`.
