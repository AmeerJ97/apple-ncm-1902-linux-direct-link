# Security

## Reporting

This is a hobby research repository, not a supported product. There is no
embargo process and no response SLA.

For anything you would rather not post publicly, use GitHub's private
vulnerability reporting on this repository (Security → Report a vulnerability).
For everything else, open a normal issue.

## Kernel Module Safety

**Read this before running anything here.** The patches under `patches/` build
an out-of-tree replacement for an in-tree kernel driver. Loading one can hang
the machine, drop the network interface you are connected over, or panic the
kernel. Two of the four published variants are recorded as causing USB resets.

Do not run any of this on a machine you cannot physically reach and reboot.

Tests in this repository must:

- keep module load/unload commands explicit and visible,
- avoid persistence (no DKMS, no auto-load) until a variant is proven stable,
- document rollback to stock modules,
- verify module identity (sha256 + vermagic) before `insmod`.

`scripts/gated-usb-ncm-traffic-test.sh` enforces all four and reverts only what
its own run changed. It still needs `root` and it still loads an unsigned
out-of-tree module — read it before you run it.

## Secrets

Do not commit:

- credentials of any kind (SMB, API tokens, private keys),
- private network topology beyond RFC1918 examples,
- serial-number-rich raw logs unless scrubbed.

Captured command output is scrubbed before it is committed. Hardware addresses
that do appear in the evidence docs are locally-administered (randomized)
addresses on an ad-hoc point-to-point link, not burned-in identifiers.
