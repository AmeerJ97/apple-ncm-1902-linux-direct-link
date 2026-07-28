# Driver patches — Apple `05ac:1902` CDC-NCM

Patches against `drivers/net/usb/cdc_ncm.c`.

**Start with `0005`.** It is the only patch here that applies to a stock kernel,
and it is the only one that is upstream-shaped. Patches `0001`–`0004` are a
preserved lab record of dead ends and do not apply to vanilla source — see
"Provenance" below.

## 0005 — the one to use

`0005-apple-1902-upstream-shaped-if0-if2.patch` — 8 lines against **pristine
Linux v6.17**:

```c
/* Mac (Apple Silicon, USB-C direct networking) */
{ USB_DEVICE_INTERFACE_NUMBER(0x05ac, 0x1902, 0),
	.driver_info = (unsigned long)&apple_private_interface_info,
},
{ USB_DEVICE_INTERFACE_NUMBER(0x05ac, 0x1902, 2),
	.driver_info = (unsigned long)&apple_private_interface_info,
},
```

It is structurally identical to the accepted upstream commit
[`a5148bc2fa27`](https://git.kernel.org/linus/a5148bc2fa27) *("net: usb:
cdc_ncm: add Apple Mac USB-C direct networking quirk", 2026-04-29)*, which does
exactly this for product ID `05ac:1905`. Only the product ID differs. That
commit is **not** in v6.17 — it postdates it — which is why the entries must be
added by hand on this kernel.

No new `driver_info` is introduced. `apple_private_interface_info` already
exists in v6.17 (added 2024 by `3ec8d7572a69`, *"CDC-NCM: add support for
Apple's private interface"*). Its one meaningful difference from the sibling
`apple_tethering_interface_info` is the **absence of `FLAG_LINK_INTR`**, so
usbnet does not require an interrupt endpoint — which is precisely what the
endpoint-less Apple Mac NCM interface needs. That is the real content of the
"NO_INTERRUPT" fix described in
[`../docs/RESULTS_20260724_stable-link.md`](../docs/RESULTS_20260724_stable-link.md).

### Build and verify

```sh
# fetch the matching source, apply, build out-of-tree
curl -O https://raw.githubusercontent.com/torvalds/linux/v6.17/drivers/net/usb/cdc_ncm.c
patch -p0 cdc_ncm.c < 0005-apple-1902-upstream-shaped-if0-if2.patch
printf 'obj-m := cdc_ncm.o\nall:\n\t$(MAKE) -C /lib/modules/$(shell uname -r)/build M=$(CURDIR) modules\n' > Makefile
make
modinfo ./cdc_ncm.ko | grep 1902
```

Verified on **6.17.0-35-generic**: builds clean, and an unmodified build of the
same source produces an ID-table identical to Ubuntu's shipped `cdc_ncm`, which
confirms vanilla v6.17 matches this distro kernel for this file. The patched
module reports:

```text
alias    usb:v05ACp1902d*dc*dsc*dp*ic*isc*ip*in00*
alias    usb:v05ACp1902d*dc*dsc*dp*ic*isc*ip*in02*
vermagic 6.17.0-35-generic SMP preempt mod_unload modversions
```

Those `in00` + `in02` aliases match what `DRIVER_ARTIFACTS.md` recorded for the
lost if0+if2 artifact.

**Status: builds and loads-ready, NOT yet hardware-validated.** No traffic run
has been done with this module. Until one is, treat it as a well-founded
reconstruction, not a reproduction of the published result.

## Provenance — why 0001–0004 do not apply to stock

Those four were cut against a `cdc_ncm.c` from the investigation tree that had
**already been modified by hand** before any `1902` work began. That file
carries a locally written `apple_ncm_info` and an `05ac:1905` entry which are
*not* upstream code:

- vanilla v6.17 contains **no** `apple_ncm_info` and **no** `05ac:1905` entry
- the local `apple_ncm_info` uses a bespoke `.bind = cdc_ncm_apple_bind` helper
  and omits `FLAG_SEND_ZLP`
- upstream's quirk uses `apple_private_interface_info` instead, which the local
  baseline does not contain at all

An earlier revision of this file claimed the baseline "already contains
upstream's accepted `05ac:1905` Apple quirk." **That was wrong** — it conflated
the local `apple_ncm_info` with upstream's `apple_private_interface_info`. The
repository's own [`../docs/UPSTREAM_RESEARCH.md`](../docs/UPSTREAM_RESEARCH.md)
had the distinction right; the error was introduced here.

Consequence: `0001`–`0004` will not apply to a stock kernel tree. They are kept
as a record of the investigation, not as usable patches.

### The historical series

| Patch | What it does | Verdict |
|---|---|---|
| `0001-apple-1902-two-interface-match.patch` | Adds a `05ac:1902` entry pointing at the local `apple_ncm_info`. | Binds, but the generic interface match is too broad. Superseded by `0005`. |
| `0002-apple-1902-if0-nogeneric-forcecarrier.patch` | Restricts to interface 0; forces carrier on at bind. | **DEAD** — causes USB device reset. |
| `0003-apple-1902-if0-nogeneric-nocarrier.patch` | Same match; leaves carrier off at bind. | Binds and is stable 60 s, but the netdev stays `NO-CARRIER`, so Linux drops TX locally. No traffic. |
| `0004-apple-1902-carrier-on-open.patch` | Private `ndo_open` raising carrier after `usbnet_open`. | **DEAD** — passes traffic but re-enumerates under load. Root cause was USB3 LPM, not carrier timing. |

They share a normalized baseline (`sha256
1c45ea17553363dbbb3badfa9ac2bf0b5f820ad78daab891516a6391ddfb357f`) with one
unrelated kernel-compat hunk pre-applied (`hrtimer_init` + `.function` →
`hrtimer_setup`, upstream `d1ba57528f44`), so each patch is purely its `1902`
change. Each reproduces its recorded variant byte-for-byte.

## Remember the actual fix

The driver patch alone is not sufficient. The resets were caused by **USB3 Link
Power Management**, and disabling it is a separate, driver-independent step:

```sh
echo '05ac:1902:k' > /sys/module/usbcore/parameters/quirks   # k = USB_QUIRK_NO_LPM
# then replug so the device enumerates with LPM disabled
```

## Licensing

`drivers/net/usb/cdc_ncm.c` is offered under a choice of GPL-2.0 or
BSD-2-Clause. These patches are derivative works of it and are available under
the same choice of terms, notwithstanding the repository's top-level GPL-2.0
`LICENSE`. Copyright is held by ST-Ericsson and the file's upstream
contributors.
