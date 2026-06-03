# Software Architecture Research

Last updated: 2026-06-03.

## Scope

This project is no longer allowed to grow as a pile of ad hoc shell snippets.
The harness controls kernel modules, USB authorization, driver binding, network
manager state, route selection, packet probes, long-running monitors, and
Mac/PC evidence correlation. That is enough protocol and process complexity to
require an explicit application architecture.

## Sources Reviewed

- USBGuard: <https://github.com/USBGuard/usbguard>
- USBGuard portability model: <https://usbguard.github.io/documentation/portability>
- libudev manual: <https://man.archlinux.org/man/core/systemd-libs/libudev.3.en>
- libusb hotplug API: <https://libusb.sourceforge.io/api-1.0/group__libusb__hotplug.html>
- libkmod module API: <https://kmod-project.github.io/kmod/libkmod-libkmod-module.html>
- libnl route/link API: <https://www.infradead.org/~tgr/libnl/doc/route.html>
- libnm usage: <https://networkmanager.dev/docs/libnm/latest/usage.html>
- Boost.Statechart: <https://www.boost.org/doc/libs/develop/libs/statechart/doc/index.html>
- Boost.MSM: <https://www.boost.org/doc/libs/latest/doc/antora/msm/index.html>
- CLI11: <https://github.com/CLIUtils/CLI11>
- Catch2: <https://catch2.org/>
- Linux USB authorization: <https://www.kernel.org/doc/html/v5.9/usb/authorization.html>
- GNU Bash signal behavior: <https://www.gnu.org/s/bash/manual/html_node/Signals.html>
- Google Shell Style Guide: <https://google.github.io/styleguide/shellguide.html>
- Upstream Apple CDC-NCM patch: <https://www.spinics.net/lists/kernel/msg6179129.html>

## Findings

### Shell Is The Wrong Primary Runtime

Shell remains useful for tiny wrappers and direct operator commands. It is a bad
primary runtime for this harness because the harness needs:

```text
structured state
typed event records
timeouts and subprocess cleanup
multiple long-running monitors
machine-readable logs
rollback plans
fixture-based tests
cross-platform Mac/PC protocol messages
```

The Bash manual's signal behavior is subtle around traps, foreground commands,
background jobs, and `wait`. More importantly, adjacent mature implementations
for this problem space are C/C++ or C libraries: USBGuard, libudev, libkmod,
libnl, libnm, and libusb. A C++20 harness can wrap these APIs with RAII and
typed state instead of converting every system fact through terminal text.

Policy:

```text
Shell scripts may remain as thin wrappers.
The next real harness should be C++20.
Python is acceptable only for offline log analysis utilities.
```

### The Harness Is A Protocol State Machine

This project has a finite sequence of legal transitions:

```text
PREPARE
DISCONNECT_CONFIRMED
ARM_DRIVER
AUTHORIZE_OR_CONNECT
BIND_AND_STABILIZE
CONFIGURE_DIRECT_IP
TRAFFIC_WINDOW
HOLD_OR_TEARDOWN
```

Each transition has guards and failure conditions. Encoding those transitions as
a state machine is more reliable than nested shell conditionals because illegal
or premature operations can be rejected centrally.

Required state-machine properties:

```text
explicit states and events
guard predicates with evidence
entry and exit actions
single owner of rollback state
machine-readable transition log
no implicit fall-through from failure to traffic
```

### USB Enumeration Cannot Be Reimplemented In The Harness

Linux USB authorization documentation shows user space can control whether a
device or interface is authorized. It does not make user space the USB host
controller. The harness can gate authorization and driver probing; it cannot
replace xHCI link training or usbcore enumeration.

Correct boundary:

```text
harness controls: authorization, binding, module autoload, network state
kernel controls: attach, reset, descriptor reads, configuration, enumeration
```

### Network Management Must Be An Adapter, Not Inline Commands

NetworkManager documents `nmcli device set ... managed ...`, device status,
monitoring, and connection activation. The harness should not scatter `nmcli`
calls through test logic.

Policy:

```text
NetworkManager operations live behind a NetworkManagerAdapter.
Each operation records before/after state.
Any unmanaged/managed change has an explicit rollback entry.
```

### Logging Must Be Dual-Format

Humans need a concise live view. The application needs structured evidence.

Required outputs:

```text
live terminal summary:
  color-coded current state and last event

JSONL event log:
  one object per transition, observation, command, and failure

TSV summary:
  compact cross-machine timeline for quick inspection

raw command logs:
  stdout/stderr/status for every external command
```

C++ logging can use a small local writer, `fmt`/`spdlog`, or another reviewed
logging library. Protocol evidence should still be explicit JSONL records
rather than human log parsing.

### Process Management Must Be Centralized

The harness launches monitors (`journalctl`, `udevadm`, optional packet capture,
Mac-side collection) and short-lived probes (`ip`, `nmcli`, `lsusb`, `modinfo`).

Required process rules:

```text
all subprocesses created by one ProcessManager
every command has timeout policy
every command has captured command/returncode/stdout/stderr
long-running processes have pid, start time, stop signal, and stop result
timeout cleanup uses terminate -> wait -> kill escalation
no background process may survive normal application exit unless explicitly held
```

### Driver Artifacts Need Manifests

The harness must not accept "some .ko in the directory" as an input. A module
artifact needs a manifest:

```text
path
sha256
build source hash
kernel vermagic
modinfo aliases
expected product ID
expected interface numbers
expected semantic family
```

This prevents loading the wrong variant by filename accident.

### Fail Closed

Any of these conditions must stop the traffic window:

```text
unexpected USB disconnect
unexpected cdc_mbim autoload
unexpected route fallback to LAN
interface disappearance
module alias mismatch
wrong kernel vermagic
Mac route not on en3
PC route not on direct interface
```

The harness should then preserve evidence and run only the rollback actions that
were registered before the failure.

## Architecture Decision

This document originally concluded that the next-generation harness should use
Python for live control. That was too shallow: it rejected shell correctly but
did not research adjacent C/C++ implementations first.

Current decision:

```text
C++20 control-plane core
thin shell wrappers only for bootstrap
Python only for offline analysis utilities, not live control
```

The corrected architecture is documented in:

```text
docs/CPP_REFERENCE_ARCHITECTURE.md
docs/ADRS.md ADR-0005 and ADR-0006
```

Thin shell wrappers may remain only to find the repository root, preserve
intentional environment variables, and exec the compiled harness. They should
not contain protocol logic.
