# USB NCM Direct Link

This repository tracks a PC-to-Mac direct USB-C networking investigation.
It is intended to become a reusable public project for diagnosing and enabling
direct cable networking between Linux hosts and Apple Silicon Macs that expose
Apple USB CDC-NCM devices.

> **Status: work in progress — a learning project.** Kept as a running lab
> notebook on purpose: dead ends, corrections, and dated snapshots included.

## Architecture

Mac → PC is a direct USB-C CDC-NCM cable (the stabilized 10 Gb/s link). The
longer-term idea is a **directional split** — send bulk one way over the cable
and carry the return path over a separate 5G radio, so the cable stays a
one-way firehose.

```mermaid
flowchart LR
  Mac["🍎 MacBook · Apple Silicon<br/>USB device 05ac:1902 · en3"]
  PC["🐧 Linux PC<br/>cdc_ncm · enx… · 10.77.0.1"]
  Mac == "USB-C · SuperSpeed+ 10 Gb/s downlink<br/>bulk · LPM off ⇒ stable" ==> PC
  PC -. "5G phased-array uplink · WIP" .-> Mac
```

*Solid = working today (stabilized cable). Dashed = the WIP directional idea:
push the return path off the cable and onto 5G.*

## Current Scope

- Linux PC observes the Mac as USB device `05ac:1902 Apple, Inc. MacBook Pro`.
- The link enumerates as USB 3.2, SuperSpeed Plus Gen 2x1, 10 Gb/s.
- The PC does not see a Thunderbolt/USB4 domain for this connection.
- Stock Linux `cdc_ncm` does not bind Apple `05ac:1902` correctly.
- A patched `cdc_ncm` (upstream-shaped, `NO_INTERRUPT` bind) now binds and — with
  USB3 LPM disabled — holds a **stable** link under saturation. See
  [docs/RESULTS_20260724_stable-link.md](docs/RESULTS_20260724_stable-link.md).

## Validated Findings

Validated facts are tracked in [docs/VALIDATED_FINDINGS.md](docs/VALIDATED_FINDINGS.md).
Hypotheses and next design work are tracked in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
Upstream kernel research is tracked in [docs/UPSTREAM_RESEARCH.md](docs/UPSTREAM_RESEARCH.md).
Control boundaries are tracked in [docs/CONTROL_BOUNDARIES.md](docs/CONTROL_BOUNDARIES.md).
Driver artifacts are tracked in [docs/DRIVER_ARTIFACTS.md](docs/DRIVER_ARTIFACTS.md).
Software architecture research is tracked in
[docs/SOFTWARE_ARCHITECTURE_RESEARCH.md](docs/SOFTWARE_ARCHITECTURE_RESEARCH.md).
The corrected C++ reference architecture is tracked in
[docs/CPP_REFERENCE_ARCHITECTURE.md](docs/CPP_REFERENCE_ARCHITECTURE.md).
The next-generation harness design is tracked in
[docs/HARNESS_ARCHITECTURE.md](docs/HARNESS_ARCHITECTURE.md), with decisions in
[docs/ADRS.md](docs/ADRS.md).
The current dual-side evidence review is tracked in
[docs/RUN_20260603_1748_ANALYSIS.md](docs/RUN_20260603_1748_ANALYSIS.md).
The next-test design gate is tracked in [docs/NEXT_TEST_DESIGN.md](docs/NEXT_TEST_DESIGN.md).

## Scripts

Canonical operator scripts live under [scripts/](scripts/).

Current script:

```bash
sudo ./scripts/interactive-usb-ncm-flap-test.sh raw
sudo TEST_MODULE=/path/to/cdc_ncm.apple1902-if0-nogeneric.ko ./scripts/interactive-usb-ncm-flap-test.sh driver
```

The script is interactive by design. It tells the operator exactly when to
unplug and replug the USB-C cable, waits for the device to appear or disappear,
then captures kernel evidence.

## Build

There is no packaged build yet. Kernel module variants currently build in the
working investigation tree, not in this public-ready repo.

## Test

Run shell syntax checks:

```bash
bash -n scripts/interactive-usb-ncm-flap-test.sh
bash -n scripts/interactive-usb-ncm-traffic-test.sh
python3 -m py_compile scripts/analyze-dual-monitor-run.py
```

Run operational diagnostics:

```bash
sudo ./scripts/interactive-usb-ncm-flap-test.sh raw
sudo TEST_MODULE=/absolute/path/to/test-module.ko ./scripts/interactive-usb-ncm-flap-test.sh driver
```

## Security

Do not commit serial numbers, private hostnames, credentials, SMB credentials,
or private network topology beyond generic RFC1918 examples. Captured command
output must be scrubbed before it is committed.
