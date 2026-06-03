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
## Harness Quality Bar

No further live operator-run harness should be treated as acceptable unless it
has:

```text
implemented as a reviewed C++20 control-plane core, not new shell logic
explicit finite-state-machine model
unit tests for legal and illegal transitions
fake-adapter dry run
module manifest validation
structured JSONL/TSV evidence output
centralized subprocess timeout and cleanup policy
rollback action registry
route-fallback detection test
USB disconnect detection test
clear live terminal summary
```

Existing shell scripts are allowed only as captured-evidence tools and migration
references. New protocol orchestration belongs in the C++ harness described in
`docs/HARNESS_ARCHITECTURE.md` and `docs/CPP_REFERENCE_ARCHITECTURE.md`.
