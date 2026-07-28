# Changelog

## Unreleased

### 2026-07-27 — upstream-shaped driver patch rebuilt

- Added `patches/0005-apple-1902-upstream-shaped-if0-if2.patch`: eight lines
  against pristine Linux v6.17 binding `05ac:1902` interfaces 0 and 2 to the
  existing `apple_private_interface_info`, mirroring accepted upstream commit
  `a5148bc2fa27` (verified to exist; it does the same for `05ac:1905` and is
  not in v6.17). Builds clean on 6.17.0-35-generic; an unmodified build of the
  same source reproduces Ubuntu's shipped ID-table exactly, and the patched
  build's `in00`/`in02` aliases match those recorded for the lost artifact.
  Not yet loaded or traffic-tested.
- **Corrected a false claim in `patches/README.md`**: it stated the 0001–0004
  baseline "already contains upstream's accepted 05ac:1905 Apple quirk". It
  does not. That baseline carries a locally hand-written `apple_ncm_info` with
  a bespoke `cdc_ncm_apple_bind`; vanilla v6.17 has neither that symbol nor any
  `05ac:1905` entry, and upstream uses `apple_private_interface_info` instead.
  Consequence, now documented: 0001–0004 do not apply to a stock kernel tree
  and are historical record only. `docs/UPSTREAM_RESEARCH.md` had the
  distinction right; the error was introduced in `patches/README.md`.
- Documented why the `new_id` runtime shortcut cannot replace the patch: refto
  resolves by vendor+product to the first table entry, which for `12a8`/`12ab`
  is the tethering variant carrying `FLAG_LINK_INTR` — the one flag whose
  absence the endpoint-less Apple interface depends on.
- Exhaustive search for the lost module (27,773 candidates across all local
  filesystems, plus the directly attached Mac) found no match, confirming it is
  unrecoverable.

### 2026-07-27 — prepared for public release

- Added `LICENSE` (GPL-2.0) and per-file licensing note for the driver patches.
- Published `patches/0001`–`0004`: the four recoverable `cdc_ncm` variants,
  each verified to reproduce its recorded source byte-for-byte, with an
  unrelated `hrtimer_setup` kernel-compat hunk normalized out.
- Added `docs/DRIVER_STATUS.md` recording that the module behind the
  stable-link result (`bca12e7a…`, vermagic `6.17.0-35-generic`) is lost —
  no surviving binary or source — so the headline result is documented but not
  reproducible from this repository.
- Removed the harness's default `EXPECTED_SHA256`, which pinned that lost
  module and would have failed the PREPARE gate for every user.
- Split `MAC_USER` into `OP_USER` (local operator) and `MAC_USER` (remote
  login); the two were conflated, silently requiring identical usernames on
  both hosts. `MAC_HOST`/`MAC_USER` are now required, `LAN_IF` optional, and
  the kernel-log bus id is derived from sysfs instead of hardcoded.
- Removed site-specific paths from all scripts and docs.
- Moved the unimplemented C++ harness design under `docs/design/` behind an
  explicit "not implemented" banner; withdrew the `QUALITY.md` mandate that all
  future harness work be C++.
- Added CI (shell syntax, shellcheck, py_compile, patch well-formedness,
  personal-path guard); removed the empty `opengrep.yml` and the inert
  `sonar-project.properties`; untracked agent checkpoint artifacts.
- Marked the 2026-06-03 driver-status section of `ARCHITECTURE.md` superseded.

### Investigation log

- Recorded the stable direct link: root cause identified as USB3 LPM (U1/U2) on
  a marginal 10 Gb/s SuperSpeed link, not driver carrier logic. 60 s window with
  0 resets and 0% loss, then ~4 GB moved under saturation with zero errors.
- Added the gated operator harness (hard gates, signal-safe idempotent
  rollback, module identity verification, dual-side assertions).
- Recorded the rate-limit-then-VBUS-cut experiment design.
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
