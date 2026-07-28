# Driver Status — what is and is not reproducible

Last updated: 2026-07-27.

## Summary

| | |
|---|---|
| The module that produced the published result | **lost** — binary and source both gone |
| A rebuilt, upstream-shaped replacement | **exists** — [`../patches/0005`](../patches/0005-apple-1902-upstream-shaped-if0-if2.patch), builds clean on 6.17.0-35-generic |
| Hardware validation of that replacement | **not done** — no traffic run yet |
| The root-cause finding (USB3 LPM) | unaffected, reproducible on stock kernels |

## The lost artifact

[`RESULTS_20260724_stable-link.md`](RESULTS_20260724_stable-link.md) reports a
stable, saturation-surviving link produced by a module recorded as:

```text
sha256   = bca12e7a8ac0449c87e127fefef58f243c8b72d40d8cc2217973b93b390bc60e
vermagic = 6.17.0-35-generic
```

Neither that binary nor its source survives. Verified 2026-07-27:

- A hash sweep over 27,773 candidate files across every mounted local
  filesystem found **no** match for `bca12e7a…`.
- The directly connected Mac was also searched — nothing.
- Every surviving `.ko` in the investigation tree is vermagic
  `6.17.0-14-generic`, an older kernel than the result was produced on.
- Per [`DRIVER_ARTIFACTS.md`](DRIVER_ARTIFACTS.md) the upstream-shaped variants
  were built in `/tmp/apple-ncm-upstream-private-*-build`; those directories
  have been cleaned.
- No surviving `.c` corresponds to the upstream-private variant. The newest
  source in the tree is the carrier-on-open variant, which is marked dead.

The loss is of the *artifact*, not the *evidence*. The run logs, dual-side
correlation, and root-cause analysis stand on their own recorded output.

## What replaced it

Rather than recover the binary, the variant was **rebuilt from upstream's own
shape**. [`../patches/0005`](../patches/0005-apple-1902-upstream-shaped-if0-if2.patch)
adds two ID-table entries binding `05ac:1902` interfaces 0 and 2 to the existing
`apple_private_interface_info`, mirroring accepted upstream commit
`a5148bc2fa27` (which does the same for `05ac:1905`).

This is arguably a better artifact than the one lost: it is eight lines against
pristine v6.17, introduces no new `driver_info`, and carries none of the
bespoke carrier-timing code the investigation later killed.

Verified on 6.17.0-35-generic:

- an unmodified build of vanilla v6.17 `cdc_ncm.c` yields an ID-table identical
  to Ubuntu's shipped module, confirming the source matches this distro kernel
- the patched build compiles clean and exposes `in00` + `in02` aliases matching
  what `DRIVER_ARTIFACTS.md` recorded for the lost if0+if2 artifact
- vermagic matches the running kernel exactly

**It has not been loaded or traffic-tested.** Until it is, the published
stable-link result remains documented-but-unreproduced.

## Why the runtime shortcut does not work

`new_id` can add a device ID to a loaded driver without patching, and it can
copy `driver_info` from an existing table entry via its refto form. That fails
here: refto resolves by vendor+product to the **first** matching entry, and for
both `05ac:12a8` and `05ac:12ab` that is the interface-2 entry, which uses
`apple_tethering_interface_info`. That struct carries `FLAG_LINK_INTR` and so
requires an interrupt endpoint the Apple Mac NCM interface does not have.
There is no vendor+product whose first entry uses
`apple_private_interface_info`, so the patch cannot be avoided.

That flag is the whole distinction: `apple_private_interface_info` differs from
`apple_tethering_interface_info` **only** by the absence of `FLAG_LINK_INTR`.

## Next

1. Load `0005` and run the gated harness for a full traffic window. This is the
   one remaining step to close the reproducibility gap.
2. Confirm whether `NO_LPM` is still required with this variant, or whether the
   upstream-shaped bind alone is stable.
3. Long-duration soak; persistence via udev + systemd.
