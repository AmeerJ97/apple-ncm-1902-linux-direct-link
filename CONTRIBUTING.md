# Contributing

This is a personal lab notebook that happens to be public. Issues and
corrections are welcome — especially from anyone with `05ac:1902` hardware or
kernel USB expertise. There is no roadmap obligation and no response SLA.

The rules below are what the existing commits were held to.

## Branches

- `main` is canonical and should stay releasable.
- Use `docs/*`, `fix/*`, `feat/*`, or `chore/*` branches for changes.

## Commit Standard

For meaningful changes, commits should explain intent, constraints, validation,
and known gaps. Small docs-only commits may use a concise subject plus evidence.

## Evidence Standard

Do not mark an investigation result as valid unless it has command evidence.
Keep guesses in the architecture or hypotheses sections, not in validated
findings.

## Operator Scripts

Scripts that require physical cable actions must be interactive and explicit:

- tell the operator when to unplug,
- wait for device absence,
- tell the operator when to replug,
- wait for device presence,
- capture time-scoped evidence.

Do not write scripts that assume the operator changed cable state during a
plain `sleep`.

