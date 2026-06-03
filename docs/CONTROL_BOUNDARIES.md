# Control Boundaries

Last updated: 2026-06-03.

## What Can Be Controlled From Linux User Space

The PC can build a strong control plane around the direct USB-C link:

```text
kernel module autoload:
  block cdc_ncm/cdc_mbim modalias loading during controlled tests

USB device authorization:
  hold a USB device unauthorized through /sys/bus/usb/devices/.../authorized
  authorize it only after monitors and driver state are ready

driver binding:
  load exactly one test module
  bind or unbind a USB interface from a specific driver

network management:
  keep NetworkManager from managing the test interface
  prevent DHCP or automatic route changes on the PC side

IP and route state:
  assign 10.77.0.1/24 only after the stable interface exists
  require route 10.77.0.2 dev <direct-iface> before traffic
  remove the address and route during teardown

traffic injection:
  send only explicit ping/iperf/test packets during the traffic window
  capture counters before and after

observability:
  stream kernel events, udev events, link state, route state, neighbor state,
  module state, and Mac-side TSV/JSONL samples into one timeline
```

The Mac side can similarly control:

```text
network service state for the USB-NCM interface
static address 10.77.0.2
route to 10.77.0.1
DHCP/configd behavior as far as macOS exposes it
packet capture when run with the required permissions
unified-log USB and AppleUSBNetworking events
```

## What Cannot Be Manually Driven From Normal User Space

The actual USB link setup is not a TCP-style SYN/ACK sequence that a shell
script can manually emit. On this PC, Linux is the USB host. The xHCI host
controller and kernel USB core own:

```text
USB-C attach detection
SuperSpeed link training
device reset
descriptor reads during enumeration
configuration selection
interface discovery
standard USB control transfer sequencing during enumeration
```

A normal script cannot bit-bang or replay those steps while the kernel owns the
host controller. To do that literally would require one of:

```text
custom kernel/xHCI driver work
USB host-controller instrumentation below usbcore
external USB protocol analyzer/hardware
a different role arrangement where Linux is a USB gadget, which is not this setup
```

## Practical Harness Model

The right harness is therefore a gated state machine, not a fake manual USB
enumerator:

```text
PREPARE
  unload old test modules
  block automatic cdc_ncm/cdc_mbim loading
  mark NetworkManager unmanaged for the direct test interface pattern
  start PC and Mac monitors

DISCONNECT_CONFIRMED
  require 05ac:1902 absent

ARM_DRIVER
  load exactly one module artifact
  confirm cdc_mbim absent
  confirm expected module alias and vermagic

AUTHORIZE_OR_CONNECT
  either wait for cable connect or authorize the already-seen device
  allow kernel USB core to enumerate

BIND_AND_STABILIZE
  wait for expected interface only
  wait for stable name, or pin the interface name before assigning IP
  fail immediately on unexpected second interface, cdc_mbim autoload, or USB reset

CONFIGURE_DIRECT_IP
  assign PC 10.77.0.1/24
  require Mac en3 10.77.0.2 and route back to PC
  require PC route to 10.77.0.2 through the direct interface

TRAFFIC_WINDOW
  send explicit test traffic only
  collect packet counters and neighbor/ARP state

HOLD_OR_TEARDOWN
  if stable, hold loaded for inspection
  if failed, preserve logs, remove IP, optionally unload, and leave a clear state file
```

## Why The Current Failure Is Still Hard

The hard part is not creating a route or sending packets. That already worked.
The hard part is that traffic or carrier-up state triggers USB device
disconnect/re-enumeration on this PC/Mac pair. The dual-side run proved both:

```text
traffic passed over the direct USB-NCM link
the same link re-enumerated seconds later
```

The next useful change is therefore below the route/IP layer: the driver should
match upstream's Apple private CDC-NCM path for the observed product ID
`05ac:1902` before more traffic tests are run.
