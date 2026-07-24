# Experiment — rate-limit the link, then cut PC-side VBUS (2026-07-24)

Status: **IN PROGRESS.** Throttle stage observed. The actual VBUS-cut outcome is
**not yet measured** (see Open).

## Objective

Get a **data-only, no-power** direct link: cut the PC's VBUS to the Mac's port
(software, via `uhubctl`) so no power crosses the cable, while the USB **data**
link keeps running. Rate-limit the interface first, on the operator's hypothesis
that a quiet link survives losing VBUS.

## Hypothesis (operator)

Holding the link at a low rate lets it — and the TCP session on it — **survive
removal of PC-side VBUS** (uhubctl power off).

## Mechanism note (open question, to be settled by the test)

Two effects are being conflated and the experiment should separate them:

- **Physical link survival** on VBUS loss is governed by the USB-C Type-C state
  machine (a sink in `Attached.SNK` watches VBUS; its loss usually reads as a
  detach). That logic is **below IP and rate-independent** — so throttling is
  *not expected* to change whether the link physically drops.
- **TCP survival** *is* helped by throttling: with almost nothing in flight, a
  brief link blip loses little and the session can ride through instead of
  timing out on a large backlog.

So the throttle's expected payoff is at the TCP layer, not the PHY. The Mac is
self-powered and a DRP, so physical survival of a VBUS cut is genuinely
uncertain and only the measurement decides it. (Tagged: hypothesis vs open.)

## Method

1. Rate-limit `enx…9235` with a TBF qdisc (`tc qdisc … tbf rate 256Kbit …`).
2. Verify the target port supports **PPPS** (per-port power switching) so
   `uhubctl` can cut *only* that port.
3. With the throttle active, `uhubctl` power **off** the port; watch USB
   `devnum` / link state on Linux and `AppleUSBXDCI` / VBUS on the Mac.
4. Power back on; confirm recovery.

## Observed — throttle stage (measured)

`tc -s qdisc show dev enx…9235`, two TBF configs at `rate 256Kbit burst 10Kb`:

- **`lat 0us`** (≈ no queue) → **drop-shaping**: 592,750 B / 8,930 pkt sent,
  **66,207 dropped**, overlimits 92,515. Excess is dropped outright.
- **`lat 2.88s`** (≈ 90 KB buffer = rate × lat) → **queue-shaping**: backlog
  grows 0 → ~102 KB (~1,550 pkt) and drains at 256 Kbit; drops begin
  (339, then 901) only once the buffer fills.

Interpretation: `lat` selects **drop vs delay**; either way the link is held at a
controlled ~256 Kbit/s. Precondition for the VBUS-cut test is in place.

## Environment probe — power-control availability (this board)

- `uhubctl 2.5.0` installed.
- **No kernel USB-C / PD port control here.** `/sys/class/typec/` doesn't exist
  until `modprobe typec typec_ucsi`, and even then it's **empty** — no UCSI /
  Type-C ports enumerate (`dmesg` shows no `ucsi`/`typec`); `typec_mux` /
  `intel_pmc_mux` unavailable. So CC/PD can't be driven from software on this
  board — the only software power lever is **VBUS on/off via hub PPPS**
  (`uhubctl`), if the root hub supports it.
- `modprobe thunderbolt thunderbolt-net` produced no Thunderbolt interface —
  re-confirms no TB on this board.

## Link health (device counters, session)

`ip -s link show enx…9235`: RX **5.68 GB / 5.05 M pkt**, TX **42.5 MB / 637 k
pkt**, **0 errors, 0 dropped, 0 carrier**. Forward/reverse asymmetry ~134:1 —
the PC is already effectively ACK-only in practice, which is the whole premise
of the throttle idea.

## Open / NOT yet measured

- **PPPS support** on the rear 10 Gb port — `uhubctl` installed but its port-list
  / PPPS status **not yet captured**. Many Intel root hubs report no per-port
  power switching; if so, `uhubctl` can't cut that port alone. This is the gate.
- **VBUS-cut outcome** — did the (throttled) link survive `uhubctl` power off?
  **Not run / not captured.** Needs: `devnum` before/after, Linux link state,
  Mac VBUS / `handleUSBReset` log, and whether the TCP session held.
- Which effect (PHY survival vs TCP ride-through) the throttle actually buys —
  run the cut **with and without** the throttle to separate them.

## Context

Baseline link is stable (see `RESULTS_20260724_stable-link.md`): USB CDC-NCM,
10.77.0.1 ⇄ 10.77.0.2, held clean under saturation with `NO_LPM`. This
experiment is a *separate* line — isolating power, not fixing the reset.
