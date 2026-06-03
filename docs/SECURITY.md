# Security

## Reporting

This is not yet published. Until publication, report issues directly to the repo
owner/operator.

## Secrets

Do not commit:

- SMB credentials,
- API tokens,
- private SSH keys,
- full private topology dumps,
- serial-number-rich raw logs unless scrubbed.

## Kernel Module Safety

Out-of-tree kernel modules can destabilize the host. Tests must:

- keep module load/unload commands explicit,
- avoid persistence until runtime behavior is stable,
- document rollback to stock modules,
- avoid DKMS installation until a driver variant is proven stable.

