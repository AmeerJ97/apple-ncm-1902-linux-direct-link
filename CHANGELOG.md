# Changelog

## Unreleased

- Initialized repository structure for Apple USB-NCM direct-link investigation.
- Added validated findings from the PC/Mac cable investigation.
- Added canonical interactive USB flap-test script.
- Recorded 2026-06-03 repeat validation that the no-carrier module remains
  stable for 60 seconds but leaves the direct USB interface at `NO-CARRIER`.
- Recorded traffic-probe evidence that Linux routes to the direct USB interface
  but drops TX locally while the Apple NCM netdev is `NO-CARRIER`.
- Recorded first validated working direct USB CDC-NCM IP link using the
  carrier-on-open module, with 4/4 ping replies and no reset events.
- Recorded post-test re-enumeration after the temporary `cdc_mbim` block was
  removed, and updated the traffic script to preserve the block when leaving
  the patched module loaded.
- Recorded repeat carrier-on-open failure where USB re-enumerated during ping,
  and hardened the traffic script so disappearing interfaces are captured as
  evidence instead of aborting before final state collection.
- Recorded dual-side PC/Mac monitor correlation showing the direct USB-NCM
  interface disappeared/reappeared on both sides, and updated the traffic script
  to wait for the stable renamed interface before assigning IP.
