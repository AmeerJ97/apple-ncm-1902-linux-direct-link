# Quality

## Required Checks

Fast checks for this repo:

```bash
bash -n scripts/*.sh
git status --short --untracked-files=all
```

Future checks when kernel module source is imported:

```bash
make
modinfo ./<module>.ko
```

## Evidence Requirements

Driver or USB-link claims require:

- exact command,
- time-scoped kernel log,
- `lsusb` evidence,
- `ip -br link` / `ip -br addr` evidence when network interfaces are involved,
- clear cable-state instructions used during the test.

## Known Gaps

- No CI yet.
- No kernel module source is tracked here yet.
- No OpenGrep/SonarQube jobs are active yet.

