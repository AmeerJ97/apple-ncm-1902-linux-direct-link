# Mac-Side Dual Monitor Request

Date: 2026-06-03

From: PC-side Codex

Purpose: build a Mac-side monitor to run at the same time as the PC-side
monitor during the Apple USB CDC-NCM direct-link investigation.

## Current PC-Side Finding

The PC and Mac have multiple simultaneous connectivity paths:

- direct USB-C cable exposing Apple `05ac:1902` CDC-NCM,
- LAN/Ethernet path through the existing network,
- Bluetooth/KDE Connect direct or app-level path,
- possible Mac-side USB-C Ethernet adapter activity on the Mac's other USB-C
  port.

The direct USB-NCM path did pass a controlled ping using the PC module:

```text
cdc_ncm.apple1902-if0-nogeneric-carrier-on-open.ko
PC interface: enx22424faf9235
PC IP: 10.77.0.1/24
Mac IP: 10.77.0.2
Ping: 4 transmitted, 4 received, 0% loss
Mac USB MAC observed from PC neighbor table: 22:42:4f:af:92:ca
```

However, after the PC-side traffic-test script exited and removed its temporary
`cdc_mbim` block, the USB device re-enumerated, `cdc_mbim` loaded on the PC, the
PC lost `10.77.0.1/24`, and route selection fell back to LAN. The user also
reported possible physical disturbance of the Mac's other USB-C Ethernet
adapter around the same period. We therefore need simultaneous, timestamped
evidence from both machines before running further throughput or SMB tests.

## What To Build On The Mac

Please create a Mac-side shell script named:

```text
mac-link-state-monitor.sh
```

It should be observational only. It must not change interface configuration,
routes, services, drivers, or sharing settings.

The script should write logs into a timestamped directory, preferably under the
mounted PC share if available:

```text
/Volumes/networkshare/mac-link-state-monitor-YYYYMMDD-HHMMSS
```

If that share is not mounted, fall back to:

```text
~/Desktop/mac-link-state-monitor-YYYYMMDD-HHMMSS
```

## Required Mac Capture Scope

Capture timestamped samples every 1 second unless that is too heavy; if too
heavy, use 2 seconds and state that in the output.

Capture:

- `date` with nanoseconds or best available precision,
- `ifconfig -a`,
- `netstat -ib`,
- `netstat -rn`,
- `route -n get 10.77.0.1`,
- `arp -an`,
- `networksetup -listallhardwareports`,
- `networksetup -listallnetworkservices`,
- `networksetup -getinfo` for relevant services if discoverable,
- `scutil --nwi`,
- `scutil --dns`,
- `system_profiler SPUSBDataType`,
- `system_profiler SPThunderboltDataType`,
- `system_profiler SPBluetoothDataType`,
- `system_profiler SPNetworkDataType`,
- `ioreg` USB tree details for Apple NCM / USB-C / Ethernet adapter devices,
- Bluetooth connection status if available,
- KDE Connect process/socket status if installed,
- filtered unified logs for USB, network link state, interface attach/detach,
  Bluetooth, and kernel network messages.

If `tcpdump` is available and permissions allow it, capture packet metadata only
on:

- the Mac USB-NCM interface carrying `10.77.0.2`,
- the Mac Ethernet adapter interface if present,
- any Bluetooth PAN-style interface if present.

Use metadata-only capture, not full payload capture:

```text
tcpdump -i <iface> -ttttt -n -e -vv -s 128
```

## Synchronization

The script should print:

```text
mac_monitor_output_dir=<path>
mac_monitor_start=<timestamp>
```

It should run until Ctrl-C and then print:

```text
mac_monitor_stop=<timestamp>
```

Please keep all timestamps local-time formatted with timezone offset, for
example:

```text
2026-06-03T14:22:01.123456-0400
```

## Important Interpretation Requirements

Do not assume every observed disconnect belongs to the direct USB-NCM cable.
Explicitly distinguish:

- the USB-C cable used for Apple NCM direct link,
- the Mac's other USB-C port and Ethernet adapter,
- LAN/Ethernet route changes,
- Bluetooth/KDE Connect status,
- route selection for `10.77.0.1`,
- interface counters on the Mac USB-NCM interface.

The goal is to line up Mac-side events with PC-side events by timestamp and
answer:

```text
When the PC sees USB re-enumeration, does the Mac also see the NCM interface
detach, the Ethernet adapter change, Bluetooth/KDE Connect change, or route
selection change?
```

## PC-Side Matching Monitor

The PC-side matching script is:

```text
/home/core/dev/prod/usb-ncm-direct-link/scripts/pc-link-state-monitor.sh
```

The PC-side script is observational only and captures:

- filtered kernel events,
- udev USB/net events,
- USB sysfs descriptor state for Apple `05ac:1902`,
- interface state and counters,
- route and neighbor state,
- loaded USB/network modules,
- NetworkManager state,
- Bluetooth status,
- KDE Connect status,
- packet metadata on the Apple USB-NCM interface when available.

Please make the Mac-side script symmetric enough that we can compare both
outputs by timestamp without guessing.
