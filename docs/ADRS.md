# Architecture Decision Records

## ADR-0001: Rejected Earlier Python Control-Harness Direction

Status: superseded by ADR-0005.

Context:

The existing shell scripts control USB module loading, temporary modprobe block
files, cable-state prompts, monitors, IP assignment, route checks, and evidence
collection. The behavior is now too complex for shell to remain the primary
implementation language.

Original superseded decision:

The next-generation harness would have used Python for live control, with shell
only as a thin wrapper for privilege elevation and repository-root discovery.

Consequences:

- The core state machine can be unit tested with fake adapters.
- Subprocess timeout and cleanup behavior can be centralized.
- Evidence can be written as structured JSONL/TSV.
- Operator UX can be improved without intermixing terminal formatting and
  protocol logic.

Supersession note:

The original decision correctly rejected shell as the primary runtime, but it
prematurely selected Python before researching adjacent C/C++ implementations.
USBGuard, libudev, libkmod, libnl, libnm, and kernel-adjacent tooling point to a
C++ control-plane design with C system-library adapters.

## ADR-0002: Model The Workflow As A Finite State Machine

Status: accepted.

Context:

The test procedure has strict ordering requirements. Running traffic before the
module, interface, route, and Mac state are verified creates misleading results.

Decision:

The workflow will be modeled as an explicit finite state machine with guards,
events, transition evidence, and fail-closed behavior.

Consequences:

- Illegal transitions become code errors, not operator surprises.
- Every state transition records evidence.
- Failures stop the traffic window and preserve logs.

## ADR-0003: Use Adapter Boundaries Around System Commands

Status: accepted.

Context:

Inline `ip`, `nmcli`, `journalctl`, `lsusb`, `modinfo`, and sysfs operations
make the script hard to reason about and hard to test.

Decision:

All system operations go through adapters. The core application receives typed
results, not raw terminal text.

Consequences:

- Parser logic can be tested from fixtures.
- Rollback ownership is clear.
- Privileged operations are isolated and auditable.

## ADR-0004: Fail Closed On Any Route, Module, Or USB Surprise

Status: accepted.

Context:

Previous runs continued after the interface disappeared, route fell back to LAN,
or `cdc_mbim` appeared. That made output confusing and undermined trust.

Decision:

Unexpected USB disconnect, unexpected module autoload, interface disappearance,
or route fallback terminates the traffic window immediately.

Consequences:

- Some runs stop earlier.
- Evidence quality is higher.
- The harness never silently switches from direct USB to LAN.

## ADR-0005: Use C++ For The Control Harness Core

Status: accepted.

Context:

The harness is not just a convenience script. It controls and observes USB
device authorization, kernel-module loading, udev/libusb hotplug events,
NetworkManager state, route/link state, packet probes, process lifetimes, and
dual-machine evidence correlation. Adjacent mature projects and APIs are
primarily C or C++:

- USBGuard is a C++17 USB authorization daemon.
- libudev and libusb expose C APIs for USB device observation.
- libkmod exposes C APIs for kernel-module lookup, metadata, insertion, and
  removal.
- libnl exposes route/link/address APIs over NETLINK_ROUTE.
- NetworkManager exposes libnm over GLib/GObject and D-Bus.

Decision:

The next-generation harness core will be C++20. C system APIs will be wrapped
behind RAII adapters. Shell remains only for tiny bootstrap wrappers, and Python
is allowed only for offline log analysis or one-off fixture conversion.

Consequences:

- Device, module, link, route, and process lifetimes can be represented with
  explicit ownership.
- Illegal state-machine transitions can be prevented in compiled code.
- libudev/libusb/libkmod/libnl/libnm integration can avoid fragile text parsing
  where the platform provides an API.
- Tests can run against fake adapters without USB hardware.
- The project needs a real build/test baseline before any new live run.

## ADR-0006: Reuse Adjacent System Libraries Instead Of Shelling Out First

Status: accepted.

Context:

The earlier scripts rely heavily on `lsusb`, `ip`, `nmcli`, `journalctl`,
`modinfo`, and direct sysfs writes. That is useful for forensics, but brittle as
the control plane.

Decision:

Prefer library-backed adapters in this order:

```text
USB observation and authorization: libudev/sysfs, with libusb hotplug as a
  secondary observation source where useful
module metadata/loading: libkmod, with `modinfo` as a fallback verifier only
link/address/route state: libnl NETLINK_ROUTE
NetworkManager coordination: libnm or GDBus
human command fallback: centralized ProcessRunner with timeouts and logs
```

Consequences:

- The harness can distinguish API facts from command-rendering artifacts.
- Route fallback and interface rename events can be detected as state changes,
  not after-the-fact grep.
- External command execution becomes an explicit exception path.
