# Release

No releases exist yet.

## Versioning

Use semantic versions after the first reusable script or driver package is
published.

## Release Gate

Before a release:

```text
clean checkout
shell syntax checks pass
driver build works on documented kernel versions
raw USB and patched-driver smoke tests documented
rollback instructions validated
no secrets or private host data committed
```

