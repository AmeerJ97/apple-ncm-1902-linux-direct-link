# C++ Reference Architecture

Last updated: 2026-06-03.

## Why This Exists

The project needs to stop producing new operator scripts until the control plane
is designed like system software. The correct next step is not another shell
variant. It is a C++ harness whose boundaries are copied from mature adjacent
codebases and Linux system APIs.

## Reference Sources

- USBGuard: <https://github.com/USBGuard/usbguard>
- USBGuard portability model: <https://usbguard.github.io/documentation/portability>
- libudev API: <https://www.freedesktop.org/software/systemd/man/latest/libudev.html>
- libusb hotplug API: <https://libusb.sourceforge.io/api-1.0/group__libusb__hotplug.html>
- libkmod module API: <https://kmod-project.github.io/kmod/libkmod-libkmod-module.html>
- libnl route/link API: <https://www.infradead.org/~tgr/libnl/doc/route.html>
- libnm usage: <https://networkmanager.dev/docs/libnm/latest/usage.html>
- Boost.Statechart: <https://www.boost.org/doc/libs/develop/libs/statechart/doc/index.html>
- Boost.MSM: <https://www.boost.org/doc/libs/latest/doc/antora/msm/index.html>
- CLI11: <https://github.com/CLIUtils/CLI11>
- Catch2: <https://catch2.org/>
- GoogleTest: <https://google.github.io/googletest/primer.html>

## Key Research Conclusions

### USBGuard Is The Closest Architectural Neighbor

USBGuard is explicitly a USB authorization framework and daemon. It is mostly
C++ and its portability documentation describes a `Device` abstraction plus a
`DeviceManager` abstraction for discovery and authorization. That is directly
adjacent to this project.

Design to model:

```text
UsbDevice
UsbDeviceManager
LinuxUsbDevice
LinuxUsbDeviceManager
```

Design not to copy wholesale:

```text
system-wide allowlisting daemon
policy language
long-lived security service
```

This harness is an experiment/control application, not a replacement for
USBGuard.

### libusb Hotplug Is An Observation Source, Not The Owner Of Enumeration

libusb exposes hotplug callbacks for arrivals and departures, but its
documentation warns that callbacks should do minimal work and that enumerate
mode can produce duplicate or surprising callback order. The harness can use
libusb as one timestamped observation stream. It should not pretend libusb lets
us manually perform the kernel's USB enumeration sequence.

Required rule:

```text
USB link training, reset, descriptor reads, configuration, and driver binding
remain kernel-owned unless we are deliberately writing kernel code.
```

### libudev/sysfs Is The Primary Linux USB Boundary

The harness needs Linux-specific control over:

```text
/sys/bus/usb/devices/*/authorized
/sys/bus/usb/devices/*:*/authorized
/sys/bus/usb/drivers/*/bind
/sys/bus/usb/drivers/*/unbind
udev add/remove/change events
device attributes: idVendor, idProduct, speed, busnum, devnum, interfaces
```

That fits a C++ RAII wrapper over libudev plus targeted sysfs writes.

### libkmod Should Replace Ad Hoc `insmod`/`modinfo` Logic

libkmod provides APIs to inspect module metadata, lookup modules by alias/name,
load modules, remove modules, and resolve dependencies. It also exposes failure
codes instead of only terminal text.

Harness policy:

```text
never load a module without a manifest check
never load by basename when an absolute artifact was specified
never rely on filename to identify semantic variant
record libkmod metadata plus sha256 before load
```

### libnl Should Own Route/Link/Address State

NETLINK_ROUTE is the kernel API behind link, address, and route state. libnl's
route library covers links, addresses, and route objects. The harness should
detect route fallback through netlink state, not by parsing one `ip route get`
string at the end of a failed run.

Required events:

```text
link appeared
link renamed
link disappeared
carrier changed
address added/removed
route to peer changed
neighbor state changed
```

### NetworkManager Must Be Coordinated, Not Ignored

NetworkManager's own documentation says libnm is appropriate for non-trivial
NetworkManager control tools. It also warns that synchronous D-Bus calls have
ordering problems. Therefore the harness should either:

```text
use libnm async APIs through a GLib main context, or
use direct netlink/sysfs for the direct test interface and explicitly mark that
interface unmanaged through a reversible NetworkManager adapter
```

The adapter must record previous state and restore it on rollback.

### The State Machine Should Be Native C++

Boost.Statechart and Boost.MSM both exist for C++ state-machine work. The exact
library should be selected after a spike, but the model is non-negotiable:

```text
states are types or enum classes
events are typed structs
guards are testable functions
entry/exit actions register rollback
all transitions emit structured evidence
```

If dependency minimization wins, a small hand-rolled typed FSM is acceptable.
What is not acceptable is shell-style implicit fallthrough.

## Proposed C++20 Component Layout

```text
src/
  app/
    main.cpp
    Cli.cpp
    Cli.hpp
  core/
    Fsm.cpp
    Fsm.hpp
    Events.hpp
    State.hpp
    TransitionLog.hpp
    RunContext.hpp
    RollbackStack.hpp
  adapters/
    UsbDeviceManager.hpp
    LinuxUsbDeviceManager.cpp
    ModuleManager.hpp
    KmodModuleManager.cpp
    LinkRouteManager.hpp
    NlLinkRouteManager.cpp
    NetworkManager.hpp
    LibNmNetworkManager.cpp
    ProcessRunner.hpp
    PosixProcessRunner.cpp
    MacHandoff.hpp
    ShareMacHandoff.cpp
  evidence/
    JsonlWriter.cpp
    TsvWriter.cpp
    RawCommandStore.cpp
    Timeline.cpp
  ui/
    TerminalDashboard.cpp
    TerminalDashboard.hpp
tests/
  fakes/
  fixtures/
```

## External Commands Are Fallbacks

The harness may still call external commands when there is no stable library
wrapper or when recording human-verifiable evidence:

```text
journalctl
udevadm monitor
tcpdump or tshark, if explicitly enabled
```

Those commands must go through `ProcessRunner`, with timeout, stdout/stderr
files, pid tracking, stop escalation, and structured `CommandResult`.

## First Implementation Gate

Before any operator-run command exists, the repo needs:

```text
CMake project
C++20 compiler check
core FSM with fake adapters
unit tests for the 17:48 success-then-disconnect fixture
unit tests for route fallback detection
unit tests for interface rename during traffic
unit tests for unexpected cdc_mbim appearance
module manifest parser and validator
JSONL/TSV evidence writer tests
```

Only after that should a live harness command be designed.

## Candidate Libraries

Keep dependencies conservative:

```text
required first:
  libudev
  libkmod
  libnl-route-3
  libnl-3
  CMake
  Catch2 or GoogleTest

likely:
  CLI11 for CLI parsing
  nlohmann/json or json-c for evidence output
  fmt/spdlog for formatted terminal/log output

defer:
  Boost.Statechart/MSM/SML until a small spike proves the value over a local
  typed FSM
  libusb unless libudev events are insufficient
  libnm until NetworkManager coordination needs more than reversible unmanaged
  state
```

## What Can Be Salvaged

From the existing shell work:

```text
validated state names and human prompts
exact failure guards
known module variants and artifact semantics
log grep patterns converted into parser fixtures
Mac/PC timestamp correlation expectations
```

From adjacent projects:

```text
USBGuard: Device/DeviceManager abstraction and authorization mindset
systemd/udev: libudev event ownership and sysfs fact model
NetworkManager: libnm async/event-cache design warnings
libkmod: module metadata/load/remove API
libnl: link/address/route objects and netlink event stream
Boost FSM libraries: typed state-machine semantics
```

## Non-Goals

Do not build:

```text
a permanent daemon
a USBGuard replacement
a NetworkManager replacement
a user-space USB host stack
a generic packet tunnel
```

Do build:

```text
a controlled experiment harness
a repeatable evidence collector
a fail-closed direct-link validator
a reusable C++ system-control library boundary
```
