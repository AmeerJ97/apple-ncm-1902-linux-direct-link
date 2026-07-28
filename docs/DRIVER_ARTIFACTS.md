# Driver Artifacts

Last updated: 2026-06-03. **Superseded in part — read
[DRIVER_STATUS.md](DRIVER_STATUS.md) first.** This page is the 2026-06-03
snapshot of which modules existed at the time. Several of them, including the
one that later produced the stable link, no longer exist; the recoverable
sources are published as patches in [`../patches/`](../patches/).

## Existing Experimental Artifacts

These were built in a local investigation tree outside this repository (a
scratch copy of `drivers/net/usb/` plus a `Makefile`), not in a tracked path.

Known module:

```text
cdc_ncm.apple1902-if0-nogeneric-carrier-on-open.ko
```

This module can pass traffic, but repeat tests show USB disconnect and
re-enumeration. It should not be treated as the solution.

## Upstream-Shaped Artifacts Built Offline

Two additional artifacts were built without loading them:

```text
cdc_ncm.apple1902-upstream-private-if0.ko
cdc_ncm.apple1902-upstream-private-if0-if2.ko
```

Build evidence:

```text
make -C /lib/modules/6.17.0-14-generic/build M=/tmp/apple-ncm-upstream-private-if0-build modules
make -C /lib/modules/6.17.0-14-generic/build M=/tmp/apple-ncm-upstream-private-if0-if2-build modules
```

Both builds completed. The only compile warning was that the old local
`cdc_ncm_apple_bind()` helper is now unused in the generated source copy.

## Semantics Of The Upstream-Shaped Builds

These builds modify the local source copy to behave like upstream's accepted
Apple-private path:

```text
normal cdc_ncm_bind
no custom cdc_ncm_apple_open
no custom carrier-on-open hook
interrupt endpoint optional when driver_info lacks FLAG_LINK_INTR
Apple-private flags include FLAG_SEND_ZLP
```

The interface-0-only artifact has this observed `modinfo` alias for the local
Mac product ID:

```text
alias: usb:v05ACp1902d*dc*dsc*dp*ic02isc0Dip00in00*
```

The interface-0-plus-2 artifact has these observed `modinfo` aliases:

```text
alias: usb:v05ACp1902d*dc*dsc*dp*ic*isc*ip*in02*
alias: usb:v05ACp1902d*dc*dsc*dp*ic*isc*ip*in00*
```

Both artifacts still carry the source tree's existing `05ac:1905` alias. That
does not affect the observed `05ac:1902` Mac but should be cleaned up before a
public release artifact.

## Which Artifact Should Be Tested First

The first next test should use:

```text
cdc_ncm.apple1902-upstream-private-if0.ko
```

Reason:

```text
The Mac-side monitor showed usable direct address 10.77.0.2 on en3 only.
Binding interface 0 only minimizes the changed surface while replacing the
custom carrier-on-open path with upstream-shaped Apple-private behavior.
```

Only if interface 0 alone is stable but insufficient should the second test use:

```text
cdc_ncm.apple1902-upstream-private-if0-if2.ko
```
