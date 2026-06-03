#!/usr/bin/env python3
"""Summarize one PC/Mac dual-side USB-NCM monitor run.

This is offline analysis only. It reads existing captured logs and writes a
compact Markdown timeline to stdout.
"""

from __future__ import annotations

import argparse
import csv
import re
from pathlib import Path


KERNEL_KEEP = re.compile(
    r"usb 2-[34]:|cdc_ncm|cdc_mbim|usbcore: (?:registered|deregistering)",
    re.IGNORECASE,
)
MAC_KEEP = re.compile(
    r"AppleUSBXDCI|AppleUSBNetworking|IOAccessoryManager.*Port-USB-C|"
    r"IPConfiguration.*DHCP en3|ControlCenter.*en3|mDNSResponder.*via en3|"
    r"USB3 active|handleUSB",
    re.IGNORECASE,
)
SYSLOG_TIME = re.compile(r"^[A-Z][a-z]{2}\s+\d+\s+(\d\d:\d\d:\d\d)\s+")
ISO_TIME = re.compile(r"^(\d{4}-\d{2}-\d{2})T(\d\d:\d\d:\d\d)")


def read_lines(path: Path) -> list[str]:
    if not path.exists():
        return []
    return path.read_text(errors="replace").splitlines()


def pc_monitor_start_hms(pc_dir: Path) -> str | None:
    for line in read_lines(pc_dir / "monitor.log"):
        match = ISO_TIME.match(line)
        if match and "output_dir=" in line:
            return match.group(2)
    return None


def parse_kernel_events(pc_dir: Path) -> list[str]:
    start_hms = pc_monitor_start_hms(pc_dir)
    events = []
    for line in read_lines(pc_dir / "kernel-events.log"):
        match = SYSLOG_TIME.match(line)
        if start_hms and match and match.group(1) < start_hms:
            continue
        if KERNEL_KEEP.search(line):
            events.append(line)
    return events


def parse_mac_state_changes(mac_dir: Path) -> list[dict[str, str]]:
    path = mac_dir / "live-samples.tsv"
    if not path.exists():
        return []

    changes = []
    previous = None
    with path.open(newline="") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for row in reader:
            state = (
                row.get("usb_ncm_a", ""),
                row.get("usb_ncm_b", ""),
                row.get("route_10_77_0_1_iface", ""),
                row.get("arp_10_77_0_1", ""),
            )
            if state != previous:
                changes.append(row)
                previous = state
    return changes


def parse_mac_unified(mac_dir: Path, max_lines: int = 80) -> list[str]:
    events = []
    for line in read_lines(mac_dir / "events" / "unified-log-stream.log"):
        if MAC_KEEP.search(line):
            events.append(line)
            if len(events) >= max_lines:
                break
    return events


def count(pattern: str, lines: list[str]) -> int:
    rx = re.compile(pattern, re.IGNORECASE)
    return sum(1 for line in lines if rx.search(line))


def emit_report(pc_dir: Path, mac_dir: Path) -> str:
    kernel = parse_kernel_events(pc_dir)
    mac_changes = parse_mac_state_changes(mac_dir)
    mac_unified = parse_mac_unified(mac_dir)

    usb_disconnects = count(r"USB disconnect", kernel)
    usb_enumerations = count(r"new SuperSpeed", kernel)
    cdc_registers = count(r": register 'cdc_ncm'", kernel)
    cdc_unregisters = count(r"unregister 'cdc_ncm'", kernel)
    carrier_events = count(r"carrier", kernel)

    out: list[str] = []
    out.append("# Dual-Side Monitor Run Summary")
    out.append("")
    out.append(f"PC artifact: `{pc_dir}`")
    out.append(f"Mac artifact: `{mac_dir}`")
    out.append("")
    out.append("## Counts")
    out.append("")
    out.append(f"- PC USB disconnect events: `{usb_disconnects}`")
    out.append(f"- PC USB SuperSpeed enumerations: `{usb_enumerations}`")
    out.append(f"- PC cdc_ncm registrations: `{cdc_registers}`")
    out.append(f"- PC cdc_ncm unregistrations: `{cdc_unregisters}`")
    out.append(f"- PC carrier-related events: `{carrier_events}`")
    out.append(f"- Mac state changes in live TSV: `{len(mac_changes)}`")
    out.append("")
    out.append("## PC Kernel Timeline")
    out.append("")
    out.append("```text")
    out.extend(kernel)
    out.append("```")
    out.append("")
    out.append("## Mac Live-State Changes")
    out.append("")
    out.append("| sample | timestamp | usb_ncm_a | usb_ncm_b | route to PC | ARP for PC |")
    out.append("|---:|---|---|---|---|---|")
    for row in mac_changes:
        arp = row.get("arp_10_77_0_1", "").replace("|", "\\|")
        out.append(
            "| {sample} | {timestamp} | {a} | {b} | {route} | {arp} |".format(
                sample=row.get("sample", ""),
                timestamp=row.get("timestamp", ""),
                a=row.get("usb_ncm_a", ""),
                b=row.get("usb_ncm_b", ""),
                route=row.get("route_10_77_0_1_iface", ""),
                arp=arp,
            )
        )
    out.append("")
    out.append("## Mac Unified Log Excerpts")
    out.append("")
    out.append("```text")
    out.extend(mac_unified)
    out.append("```")
    out.append("")
    out.append("## Interpretation")
    out.append("")
    out.append(
        "The run contains a real direct USB-NCM traffic window if the Mac TSV "
        "shows `usb_ncm_a=en3`, route `en3`, and an ARP entry for `10.77.0.1` "
        "while the PC has `10.77.0.1/24` on the Apple NCM interface. It is not "
        "stable if later PC kernel events show `USB disconnect` for the same "
        "USB path and the Mac route falls back to `en5`."
    )
    out.append("")
    return "\n".join(out)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--pc-dir", required=True, type=Path)
    parser.add_argument("--mac-dir", required=True, type=Path)
    args = parser.parse_args()

    print(emit_report(args.pc_dir, args.mac_dir))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
