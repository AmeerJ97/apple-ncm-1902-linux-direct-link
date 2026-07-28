# Driver Status — what is and is not reproducible

Last updated: 2026-07-27.

This page exists because the repository's headline result is **not currently
reproducible from the repository**, and that needs to be stated plainly rather
than discovered by a reader who wastes an evening on it.

## The gap

[`RESULTS_20260724_stable-link.md`](RESULTS_20260724_stable-link.md) reports a
stable, saturation-surviving direct link, produced by an
"upstream-shaped Apple-private bind (`NO_INTERRUPT`), if0+if2" module:

```text
sha256   = bca12e7a8ac0449c87e127fefef58f243c8b72d40d8cc2217973b93b390bc60e
vermagic = 6.17.0-35-generic
```

**Neither that binary nor its source survives.** Verified 2026-07-27:

- No file on disk hashes to `bca12e7a…`.
- Every surviving `.ko` in the investigation tree is vermagic
  `6.17.0-14-generic` — an older kernel than the one the result was produced on.
- Per [`DRIVER_ARTIFACTS.md`](DRIVER_ARTIFACTS.md), the upstream-shaped variants
  were built in `/tmp/apple-ncm-upstream-private-*-build`. Those directories
  have since been cleaned.
- The newest surviving `cdc_ncm.c` in the tree is the **carrier-on-open**
  variant, which the results doc marks dead. No surviving `.c` corresponds to
  the upstream-private variant.

The loss is of the *artifact*, not the *evidence*. The run logs, dual-side
correlation, and root-cause analysis in `RESULTS_20260724_stable-link.md` stand
on their own recorded command output and are unaffected.

## What this means in practice

- The patches in [`../patches/`](../patches/) are the recoverable remainder.
  They are real and verified against their recorded variants, but the best of
  them (`0003`) is a no-traffic variant and the traffic-passing one (`0004`) is
  a killed hypothesis.
- `scripts/gated-usb-ncm-traffic-test.sh` **requires** you to supply your own
  `TEST_MODULE` and `EXPECTED_SHA256`. It no longer ships a default hash,
  because the only hash it could have shipped points at a module that exists
  nowhere.
- The root-cause finding — **USB3 LPM (U1/U2) on a marginal 10 Gb/s SuperSpeed
  link**, not the driver's carrier logic — is independent of the lost binary and
  is the most portable thing in this repository. `USB_QUIRK_NO_LPM` via
  `/sys/module/usbcore/parameters/quirks` is reproducible today without any
  patched module.

## Reconstructing the lost variant

Deliberately **not** attempted here. `RESULTS_20260724_stable-link.md` describes
the variant's semantics precisely enough to rewrite (upstream-shaped
`apple_private_interface_info`, `CDC_NCM_FLAG_NO_INTERRUPT` drvflag, no custom
carrier timing, `in00` + `in02` aliases), but a rewrite would be an
*unvalidated* patch presented in the position of a validated one. `CONTRIBUTING.md`
forbids exactly that.

Anyone rebuilding it should treat it as a fresh experiment: rebuild, re-run the
gated harness, and record new evidence under a new dated results doc.

## Open

- Rebuild the upstream-shaped if0+if2 variant against a current kernel and
  re-validate under the gated harness.
- Confirm whether `NO_LPM` alone, on **stock** `cdc_ncm` plus an ID-table entry
  only (`0001`), is sufficient — the results doc notes if2 binding "did not on
  its own stop the reset — LPM did," which suggests the driver change needed may
  be much smaller than the lost variant.
- Long-duration soak; persistence via udev + systemd.
