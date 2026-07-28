# Scripts

Scripts in this directory are canonical operator scripts.

Operator-script requirements are defined in [CONTRIBUTING.md](../CONTRIBUTING.md).
This directory additionally requires:

- Do not assign IPs during flap/isolation tests.
- Prefer a concise live summary plus detailed files over noisy terminal dumps.

Offline analysis:

```bash
python3 scripts/analyze-dual-monitor-run.py \
  --pc-dir ~/pc-link-monitor-YYYYMMDD-HHMMSS \
  --mac-dir /srv/networkshare/mac-link-state-monitor-YYYYMMDD-HHMMSS
```
