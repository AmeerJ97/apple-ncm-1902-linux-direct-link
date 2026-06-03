# Scripts

Scripts in this directory are canonical operator scripts.

Rules:

- Cable-state scripts must be interactive.
- Do not assume the operator unplugged or replugged during `sleep`.
- Capture time-scoped logs.
- Do not assign IPs during flap/isolation tests.
- Prefer a concise live summary plus detailed files over noisy terminal dumps.

Offline analysis:

```bash
python3 scripts/analyze-dual-monitor-run.py \
  --pc-dir /home/aj/pc-link-monitor-YYYYMMDD-HHMMSS \
  --mac-dir /home/networkshare/mac-link-state-monitor-YYYYMMDD-HHMMSS
```
