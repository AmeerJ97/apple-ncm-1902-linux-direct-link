# Harness Architecture

Last updated: 2026-06-03.

## Design Goal

Build a stable, inspectable, reversible direct-link control application. It must
make illegal sequences impossible or obvious, preserve evidence on failure, and
avoid requiring the operator to repeatedly run slightly different scripts.

## Architecture Style

Use a small C++20 hexagonal architecture:

```text
CLI
  parses arguments and selects a workflow

Application Core
  owns the finite state machine
  owns transition guards
  owns rollback registration
  emits structured events

Adapters
  UsbSysfsAdapter
  DriverModuleAdapter
  NetworkManagerAdapter
  IpRouteAdapter
  ProcessManager
  JournalAdapter
  MacHandoffAdapter
  ArtifactStore

Presentation
  live terminal renderer
  JSONL/TSV/raw-log writers
```

The core cannot shell out directly. It calls adapters. Adapters return typed
results. This makes the core testable with fake adapters and captured fixtures.

Primary implementation language:

```text
C++20
```

Primary reference architecture:

```text
docs/CPP_REFERENCE_ARCHITECTURE.md
```

## State Machine

```mermaid
stateDiagram-v2
  [*] --> PREPARE
  PREPARE --> DISCONNECT_CONFIRMED: apple_usb_absent
  DISCONNECT_CONFIRMED --> ARM_DRIVER: monitors_started
  ARM_DRIVER --> AUTHORIZE_OR_CONNECT: module_valid_loaded
  AUTHORIZE_OR_CONNECT --> BIND_AND_STABILIZE: apple_usb_present
  BIND_AND_STABILIZE --> CONFIGURE_DIRECT_IP: direct_iface_stable
  CONFIGURE_DIRECT_IP --> TRAFFIC_WINDOW: routes_verified
  TRAFFIC_WINDOW --> HOLD_OR_TEARDOWN: probe_complete
  PREPARE --> FAILED: guard_failed
  DISCONNECT_CONFIRMED --> FAILED: guard_failed
  ARM_DRIVER --> FAILED: guard_failed
  AUTHORIZE_OR_CONNECT --> FAILED: guard_failed
  BIND_AND_STABILIZE --> FAILED: guard_failed
  CONFIGURE_DIRECT_IP --> FAILED: guard_failed
  TRAFFIC_WINDOW --> FAILED: usb_disconnect_or_route_fallback
  FAILED --> HOLD_OR_TEARDOWN: evidence_preserved
  HOLD_OR_TEARDOWN --> [*]
```

## Core Data Types

The application should define stable data records:

```text
CommandResult
  argv: list[str]
  returncode: int
  stdout_path: Path
  stderr_path: Path
  started_at: datetime
  ended_at: datetime
  timeout: bool

Observation
  timestamp: datetime
  source: enum(pc_kernel, pc_usb, pc_route, mac_route, mac_usb, ...)
  fields: dict[str, str]

Transition
  from_state: State
  to_state: State
  event: str
  guard_evidence: list[Observation]

RollbackAction
  name: str
  reason: str
  execute: callable
  evidence_before: Observation

ModuleManifest
  path: Path
  sha256: str
  vermagic: str
  aliases: list[str]
  expected_pid: str
  expected_interfaces: list[int]
  semantic_family: enum(carrier_on_open, upstream_private)
```

## Adapter Contracts

### UsbSysfsAdapter

Responsibilities:

```text
find Apple 05ac:1902 device
read bus/path/devnum/speed/interfaces/drivers
read/write authorized and interface authorized where supported
trigger drivers_probe only when required
```

Hard rule:

```text
It never pretends to perform USB enumeration. It only gates kernel-owned
enumeration.
```

### DriverModuleAdapter

Responsibilities:

```text
read modinfo
verify vermagic and aliases before load
block cdc_ncm/cdc_mbim autoload using a named temporary file
load one explicit module artifact
unload only modules it loaded, unless operator explicitly allows broader cleanup
```

### NetworkManagerAdapter

Responsibilities:

```text
read device status
mark test interface unmanaged at runtime
record previous state
restore previous state during rollback
```

### IpRouteAdapter

Responsibilities:

```text
read link/addr/route/neigh state
assign direct IP
flush only the direct test interface when explicitly registered
verify route to Mac is direct before traffic
detect route fallback to LAN
```

### ProcessManager

Responsibilities:

```text
start long-running monitors
stop them with terminate/wait/kill escalation
run short commands with timeout
capture stdout/stderr to files
return CommandResult for every command
```

### MacHandoffAdapter

Responsibilities:

```text
read Mac monitor readiness from /home/networkshare
read Mac live TSV/JSONL output
correlate Mac timestamps with PC timestamps
write only individual handoff files
```

## Operator UX

The live output should be a dashboard-like state summary, not a raw dump:

```text
state
current gate
what condition is being waited for
last PC USB event
last Mac USB-NCM state
PC route to 10.77.0.2
Mac route to 10.77.0.1
module loaded and artifact hash
failure reason if any
output directory
```

The operator should never need to infer whether to plug/unplug from a passive
`sleep`. Every human action is an explicit prompt and every prompt has an
observed confirmation condition.

## Testing Strategy

Before any live run, require:

```text
unit tests for FSM legal/illegal transitions
unit tests for parser functions using captured pc/mac fixture logs
unit tests for module manifest validation
unit tests for route-fallback detection
dry-run workflow using fake adapters
shell wrapper bash -n and shellcheck where available
```

Live integration tests are last. A live test is not a substitute for the core
unit tests because the failure modes are timing-sensitive and expensive for the
operator.

## Migration Plan

1. Keep existing scripts as evidence collectors and wrappers only.
2. Build the C++20 harness core with fake adapters first.
3. Encode the state machine and tests against captured 17:48 fixtures.
4. Add real PC adapters.
5. Add Mac handoff reader.
6. Only then define the next operator-run command.
