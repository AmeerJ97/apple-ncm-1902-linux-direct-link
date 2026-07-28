# USB NCM Direct Link

Getting a **direct USB-C network link between a Linux PC and an Apple Silicon
Mac** working, where the Mac presents as USB CDC-NCM device `05ac:1902` and
stock Linux `cdc_ncm` fails to bind it usefully.

> **This is a lab notebook, not a product.** It is kept as a running record on
> purpose: dead ends, killed hypotheses, and dated snapshots included. Read
> [docs/DRIVER_STATUS.md](docs/DRIVER_STATUS.md) before trying to reproduce
> anything — the headline result is documented but **not currently reproducible
> from this repository**.

## The finding worth your time

The link resets under load. The cause was **not** the driver's carrier logic,
which is where the investigation spent most of its time.

**USB3 Link Power Management (U1/U2) on a marginal 10 Gb/s SuperSpeed link was
the trigger.** Pinning the link in U0 removed the resets:

```sh
echo '05ac:1902:k' > /sys/module/usbcore/parameters/quirks   # k = USB_QUIRK_NO_LPM
# then replug the cable so the device enumerates with LPM disabled
```

That is reproducible today on stock kernels with no patched module, and it is
the most portable thing here. Evidence, dual-side correlation, and the four
killed hypotheses: [docs/RESULTS_20260724_stable-link.md](docs/RESULTS_20260724_stable-link.md).

Once stable, the link moved ~4 GB at line rate with zero errors — 651 MB/s over
ssh, 308 MB/s over raw `nc`, both single-stream and software-limited rather
than at the link ceiling.

## Status

| | |
|---|---|
| Link enumerates | ✅ USB 3.2 SuperSpeed+ Gen 2x1, 10 Gb/s |
| Stock `cdc_ncm` binds `05ac:1902` usefully | ❌ (needs [8-line patch](patches/0005-apple-1902-upstream-shaped-if0-if2.patch)) |
| Root cause of resets identified | ✅ USB3 LPM |
| Stable link demonstrated | ✅ 60 s window, 0 resets, 0% loss, ~4 GB saturation |
| Driver patch, upstream-shaped, builds on 6.17 | ✅ `patches/0005` |
| **That patch hardware-validated** | ⏳ **not yet — see [DRIVER_STATUS](docs/DRIVER_STATUS.md)** |
| Long soak / persistence | ❌ open |

The exact module that produced the stable result was built in a temp directory
that has since been cleaned, and neither its binary nor its source survives.
Rather than leave a hole, it was **rebuilt from upstream's own shape**:
`patches/0005` adds two ID-table entries binding `05ac:1902` interfaces 0 and 2
to the existing `apple_private_interface_info`, mirroring accepted upstream
commit [`a5148bc2fa27`](https://git.kernel.org/linus/a5148bc2fa27) which does
the same for `05ac:1905`. It compiles clean against 6.17.0-35-generic and its
ID-table aliases match what was recorded for the lost artifact — but it has not
been loaded or traffic-tested, so the published result stays flagged as
unreproduced until it is.

## Architecture

Mac → PC is a direct USB-C CDC-NCM cable. The longer-term idea is a
**directional split** — bulk one way over the cable, return path over a separate
5G radio, so the cable stays a one-way firehose.

```mermaid
flowchart LR
  Mac["🍎 MacBook · Apple Silicon<br/>USB device 05ac:1902 · en3"]
  PC["🐧 Linux PC<br/>cdc_ncm · enx… · 10.77.0.1"]
  Mac == "USB-C · SuperSpeed+ 10 Gb/s downlink<br/>bulk · LPM off ⇒ stable" ==> PC
  PC -. "5G phased-array uplink · WIP" .-> Mac
```

*Solid = demonstrated. Dashed = the WIP directional idea, not built.*

## Repository map

```text
patches/     four recoverable cdc_ncm variants, each with its verdict
scripts/     operator harnesses — the shell harness produced every result here
docs/        evidence, analysis, and dated findings
docs/design/ speculative design for software that does not exist
```

### Scripts

| Script | Purpose |
|---|---|
| **`gated-usb-ncm-traffic-test.sh`** | The real harness. Hard-gated state machine with signal-safe rollback, module identity verification, and dual-side (PC + Mac over ssh) assertions. This produced the stable-link result. |
| `pc-link-state-monitor.sh` | Passive PC-side link-state capture for dual-side correlation. |
| `interactive-usb-ncm-traffic-test.sh` | Earlier interactive traffic probe. Superseded. |
| `interactive-usb-ncm-flap-test.sh` | Earliest plug/unplug isolation test. Superseded. |
| `analyze-dual-monitor-run.py` | Offline correlation of PC and Mac monitor output. |

The harnesses are interactive by design: they tell you exactly when to unplug
and replug, wait for the device to actually appear or disappear, and refuse to
assume you did it during a `sleep`.

```sh
sudo MAC_HOST=<mac-ip> MAC_USER=<mac-login> \
     TEST_MODULE=/abs/path/to/cdc_ncm.ko \
     EXPECTED_SHA256=<sha256 of that .ko> \
     bash scripts/gated-usb-ncm-traffic-test.sh

# leaves the link up on PASS; tear down explicitly:
sudo MAC_HOST=<mac-ip> MAC_USER=<mac-login> \
     bash scripts/gated-usb-ncm-traffic-test.sh teardown-run <RUNID>
```

Requires passwordless `sudo` on the Mac and its host key already in
`known_hosts` — the harness refuses to trust-on-first-use.

## Evidence

Findings are separated from guesses on purpose.

- [VALIDATED_FINDINGS.md](docs/VALIDATED_FINDINGS.md) — facts with command evidence
- [RESULTS_20260724_stable-link.md](docs/RESULTS_20260724_stable-link.md) — root cause and throughput
- [DRIVER_STATUS.md](docs/DRIVER_STATUS.md) — what is and is not reproducible
- [ARCHITECTURE.md](docs/ARCHITECTURE.md) — system model and open hypotheses
- [UPSTREAM_RESEARCH.md](docs/UPSTREAM_RESEARCH.md) — the accepted upstream `05ac:1905` quirk
- [CONTROL_BOUNDARIES.md](docs/CONTROL_BOUNDARIES.md) — what the tests may and may not touch
- [RUN_20260603_1748_ANALYSIS.md](docs/RUN_20260603_1748_ANALYSIS.md) — dual-side correlation run

## Safety

Out-of-tree kernel modules can hang or panic the host, and two of the four
published variants are recorded as causing USB resets. Do not run this on a
machine you cannot physically reach. See [SECURITY.md](docs/SECURITY.md).

## License

GPL-2.0 — see [LICENSE](LICENSE). The patches under `patches/` are derivative
works of `drivers/net/usb/cdc_ncm.c` and carry that file's choice of GPL-2.0 or
BSD-2-Clause; see [patches/README.md](patches/README.md).
