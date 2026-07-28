# Quality

## Required Checks

Fast checks for this repo:

```bash
bash -n scripts/*.sh
shellcheck -S warning scripts/*.sh
python3 -m py_compile scripts/*.py
```

These run in CI on every push (`.github/workflows/ci.yml`). Nothing beyond them
can be automated: the hardware tests need a human at the cable.

## Evidence Requirements

Driver or USB-link claims require:

- exact command,
- time-scoped kernel log,
- `lsusb` evidence,
- `ip -br link` / `ip -br addr` evidence when network interfaces are involved,
- clear cable-state instructions used during the test.

## Known Gaps

- The module that produced the published stable-link result is lost; the result
  is documented but not reproducible from this repo. See
  [DRIVER_STATUS.md](DRIVER_STATUS.md).
- No hardware CI is possible — every meaningful test needs a human to unplug a
  cable. CI covers syntax and lint only.
- No long-duration soak, and no persistence (udev + systemd) yet.

## Harness Quality Bar

Properties a live operator-run harness must have. The current shell harness
(`scripts/gated-usb-ncm-traffic-test.sh`) meets these:

```text
explicit gate sequence, every gate fails closed
rollback reverts only what the run changed, idempotent, signal-safe
module identity verified (sha256 + vermagic) before insmod
evidence retained on failure, never auto-deleted
route-fallback and USB-disconnect detection during the traffic window
clear live terminal summary
```

An earlier revision of this document mandated that all future harness work be
done as a C++20 control-plane core and forbade new shell logic. That mandate is
withdrawn — it was written before the investigation resolved and would have
required rewriting a working harness to satisfy a document. The design remains
readable under [`design/`](design/), clearly marked as unimplemented.

