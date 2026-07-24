# Results — Stable Direct Link + Throughput (2026-07-24)

Status: **RESOLVED (functional).** The Apple `05ac:1902` USB CDC-NCM direct link
between the Linux PC and the Mac now binds, carries traffic at 0% loss, and
survives full-rate saturation without a USB reset. Reached via a gated,
operator-run harness. Long-duration soak and persistence are still open.

## TL;DR

- Root cause of the resets was **USB3 Link Power Management (LPM, U1/U2)** on a
  marginal 10 Gb/s SuperSpeed link — not the driver, not the plug alone, not the
  carrier logic.
- Fix = **upstream-shaped Apple-private bind (with `NO_INTERRUPT`)** + **both NCM
  interfaces bound** + **`USB_QUIRK_NO_LPM` set before enumeration** + a firmly
  seated cable.
- With LPM disabled the link held the full 60 s traffic window and then moved
  ~4 GB at line-rate with zero errors.

## Root cause (dual-side evidence)

The Mac's USB **device** controller reset the link ~1 Hz whenever the host drove
it. macOS unified log, immediately before each reset:

```text
en3  LinkQuality = "-2"
en3  event=link_off        (anpi0 link_off at the same instant)
AppleT8103USBXDCI::handleUSBReset: Speed 'Super Speed Plus (10 Gbps)' -> 'Unknown'
```

Linux side showed the matching netdev flap (register/unregister) with the USB
**device number unchanged** — i.e. a USB reset that preserves `devnum`, not a
full re-enumeration.

Key discriminators:

- **Idle is stable.** With the cable replugged and the driver loaded but *not*
  driving traffic, a 12 s watch saw **0** resets. So the plug itself is fine.
- **Seat quality sets the survival time.** A loose seat died in ~1 s; a firm
  seat lasted ~30 s before `LinkQuality = -2`. Consistent with a marginal 10 Gb/s
  eye whose margin is consumed under load.
- **LPM is the trigger.** The only change between a run that died at 32 s and a
  run that passed the full 60 s was disabling USB3 LPM. Pinning the link in **U0**
  (no U1/U2 low-power transitions) removed the reset.

## The fix chain (each item was necessary)

1. **Dependency load.** `modprobe a b c` loads only `a` and treats `b c` as
   parameters (`mii: unknown parameter 'usbnet' ignored`), so `usbnet` never
   loaded and `insmod` failed with `Unknown symbol usbnet_* (err -2)`. Use
   **`modprobe -a mii usbnet cdc_ether`** and verify each is in `/proc/modules`.

2. **Bind.** Stock `cdc_ncm_bind` calls `cdc_ncm_bind_common(..., 0)` and returns
   `bind() failure` on Apple's endpoint-less interface. Bind **with the
   `CDC_NCM_FLAG_NO_INTERRUPT` drvflag** instead. Driver info is upstream-shaped
   (mirrors accepted commit `a5148bc2fa27`), with **no** custom carrier-on-open
   timing:

   ```c
   static const struct driver_info apple_private_interface_info = {
       .flags = FLAG_POINTTOPOINT | FLAG_NO_SETINT | FLAG_MULTI_PACKET
              | FLAG_ETHER | FLAG_SEND_ZLP,          /* no FLAG_LINK_INTR */
       .bind  = cdc_ncm_apple_private_bind,          /* -> cdc_ncm_bind_common(.., NO_INTERRUPT) */
       ...
   };
   ```

3. **Both interfaces.** Bind `05ac:1902` interface **0 and interface 2**
   (`in00` + `in02`). (Note: binding if2 did **not** on its own stop the reset —
   LPM did — but it matches upstream's `1905` handling and is retained.)

4. **Stability — disable USB3 LPM before enumeration:**

   ```sh
   echo '05ac:1902:k' > /sys/module/usbcore/parameters/quirks   # k = USB_QUIRK_NO_LPM
   # then (re)plug the cable so the device enumerates with LPM disabled
   ```

   The quirk is applied at enumeration; the global param can be restored
   afterward without un-applying it from the live device.

5. **Physical.** Seat the cable firmly and let the link settle ~12 s before
   driving it. Contact quality directly sets how long a non-LPM link would
   otherwise survive.

Built module (if0+if2 variant):

```text
sha256   = bca12e7a8ac0449c87e127fefef58f243c8b72d40d8cc2217973b93b390bc60e
vermagic = 6.17.0-35-generic
alias    = usb:v05ACp1902d*dc*dsc*dp*ic02isc0Dip00in00*
alias    = usb:v05ACp1902d*dc*dsc*dp*ic02isc0Dip00in02*
```

## Ruled out (dead hypotheses)

- carrier-on-open timing — flaps the same; not the cause.
- if0-only vs if0+if2 — both flap **without** LPM disabled.
- "plugging too fast" / bad seat as the *sole* cause — idle link is stable.
- ECN / port-22-specific / firewall / fail2ban / auth — all exonerated earlier.

## Stability result

Gated harness, `NO_LPM=1`, firm seat, 60 s traffic window:

```text
SETTLE: idle link STABLE 12s (mac handleUSBReset during idle = 0)
TRAFFIC_WINDOW: 60 s, carrier held, dual-side routes held
RESULT=PASS  stability=60s  post_baseline_resets=0  sustained_ping_loss=0%
```

## Throughput (single-stream, PC only ACKing; link = 10.77.0.1 ⇄ 10.77.0.2)

| Method | Payload | Time | Rate | Notes |
|---|---|---|---|---|
| ssh (AES) | 800 MB | 1.29 s | **651 MB/s** (~5.2 Gbit/s) | crypto path, but better buffering |
| raw `nc`  | 4.19 GB | 13.6 s | **308 MB/s** (~2.46 Gbit/s) | slower — small-chunk `nc` I/O |

- Both figures are **single-stream, software-limited**, *not* the link ceiling.
  `nc` under-performs ssh purely on I/O granularity/buffering. A single un-tuned
  stream over the ~2 ms RTT (BDP ≈ 1 MB) cannot fill the pipe.
- **Under saturation the link stayed clean:** `devnum` unchanged, 0 errors,
  0 drops, 0 carrier errors across ~4 GB.
- Reverse-channel asymmetry on a one-way transfer: PC transmitted ~0.5% of the
  bytes it received — i.e. TCP already reduces the receiver to ACKs; explicitly
  firewalling the reverse path to "ACK-only" gains effectively nothing.

## Reproduce

```sh
sudo bash scripts/gated-usb-ncm-traffic-test.sh          # NO_LPM=1 by default
# hard gates: PREPARE→DISCONNECT→ARM→AUTHORIZE→SETTLE→BIND→POST_BIND→CONFIGURE→TRAFFIC(60s)
# teardown:  sudo bash scripts/gated-usb-ncm-traffic-test.sh teardown-run <RUNID>
```

## Open items

- **True throughput ceiling** — measure with `iperf3` (parallel streams,
  `net.*` socket-buffer tuning). Single `dd|nc`/`ssh` under-reports.
- **Persistence** — auto-load the module, set the `NO_LPM` quirk, and assign the
  `/30` on plug (udev + a small systemd unit) so the link comes up without the
  harness.
- **Long soak** — hours-long run under sustained load to confirm no rare reset.
- **Upstream shape** — drop the residual `05ac:1905`/carrier-on-open code from
  the source before any public release artifact.
