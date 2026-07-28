# Driver patches — Apple `05ac:1902` CDC-NCM

Patches against `drivers/net/usb/cdc_ncm.c` from the Linux kernel tree.

**Read [`../docs/DRIVER_STATUS.md`](../docs/DRIVER_STATUS.md) before using any of
these.** None of the patches here is the variant that produced the stable link
reported in [`../docs/RESULTS_20260724_stable-link.md`](../docs/RESULTS_20260724_stable-link.md).
That variant's source was lost; this directory is the recoverable remainder.

## Baseline

All patches apply with `-p0` to a single normalized baseline: the `cdc_ncm.c`
from the investigation tree *before* any `1902` work, with one unrelated
kernel-compat hunk pre-applied (`hrtimer_init` + `.function` assignment →
`hrtimer_setup`, which changed in the 6.16→6.17 window). That hunk is not part
of the Apple quirk and was normalized out so each patch below is purely the
`1902` change.

```text
normalized baseline sha256 = 1c45ea17553363dbbb3badfa9ac2bf0b5f820ad78daab891516a6391ddfb357f
```

Each patch was verified to reproduce its recorded variant byte-for-byte from
that baseline. Note the baseline **already contains** upstream's accepted
`05ac:1905` Apple quirk and its `apple_ncm_info`; these patches extend that
existing path to the `1902` product ID rather than introducing it.

## The series

Read this as a dated lab record, not a menu. Each entry is an experiment with a
verdict, and the later ones supersede the earlier ones.

| Patch | What it does | Verdict |
|---|---|---|
| `0001-apple-1902-two-interface-match.patch` | Adds a `05ac:1902` ID-table entry pointing at the existing `apple_ncm_info`. | Binds, but the generic interface match is too broad. Superseded. |
| `0002-apple-1902-if0-nogeneric-forcecarrier.patch` | Restricts the match to interface 0; forces carrier on at bind. | **DEAD** — causes USB device reset. |
| `0003-apple-1902-if0-nogeneric-nocarrier.patch` | Same match; leaves carrier off at bind. | Binds and is stable for 60 s, but the netdev stays `NO-CARRIER`, so Linux drops TX locally. No traffic. |
| `0004-apple-1902-carrier-on-open.patch` | Adds a private `ndo_open` that raises carrier after `usbnet_open`. | **DEAD** — first variant to pass traffic, but not repeatably stable; re-enumerates under load. Root cause was later found to be USB3 LPM, not carrier timing. |

The `0002`/`0004` carrier-timing approach is recorded as a killed hypothesis in
[`../docs/RESULTS_20260724_stable-link.md`](../docs/RESULTS_20260724_stable-link.md).
It is preserved here because the dead end is part of the evidence, not because
it should be run.

## Applying

```sh
cp /usr/src/linux-source-$(uname -r)/drivers/net/usb/cdc_ncm.c ./cdc_ncm.c
patch -p0 cdc_ncm.c < patches/0003-apple-1902-if0-nogeneric-nocarrier.patch
```

Expect fuzz or rejects on any kernel other than the 6.17 series. Out-of-tree
kernel modules can destabilize the host — see
[`../docs/SECURITY.md`](../docs/SECURITY.md).

## Licensing

`drivers/net/usb/cdc_ncm.c` is offered under a choice of GPL-2.0 or
BSD-2-Clause. These patches are derivative works of that file and are available
under the same choice of terms, notwithstanding the repository's top-level
GPL-2.0 `LICENSE`. Original copyright is held by ST-Ericsson and the file's
upstream contributors.
