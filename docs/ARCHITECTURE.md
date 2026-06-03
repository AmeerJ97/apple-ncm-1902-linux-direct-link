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

## Current Driver Problem

Raw USB is stable without Linux NCM binding. The patched NCM bind path causes
USB device reset. The likely fault surface is inside bind/setup, before any
operator-assigned IP traffic is required.

Candidate trigger points to isolate:

- data interface alternate-setting toggle,
- `GET_NTB_PARAMETERS`,
- `SET_CRC_MODE`,
- `SET_NTB_FORMAT`,
- `SET_NTB_INPUT_SIZE`,
- `SET_MAX_DATAGRAM_SIZE`,
- forced carrier state,
- usbnet registration/open behavior.

## Design Direction

Use small driver variants to isolate one behavior at a time. Each variant must
have one clear hypothesis and a 60-second interactive cable-state test.

Candidate variants:

1. Apple `05ac:1902` interface 0 only, no generic fallback.
2. Same as 1, but do not force carrier on.
3. Same as 2, but skip `cdc_ncm_setup()` host-to-device tuning.
4. Same as 3, but avoid data altsetting toggle where possible.

## Non-Goals

- Do not route traffic through the LAN/router path for the direct-link goal.
- Do not use symlink share workarounds.
- Do not bulk-copy staging share contents into `/home/networkshare`.

