# Next Test Design

This document defines the next test only after the logs and upstream driver
research are accounted for. It is not a request to run anything yet.

## Do Not Repeat Yet

Do not run another `carrier-on-open` traffic test as-is. It has already proven
the useful fact: traffic can pass, but the path can re-enumerate. Repeating the
same module mainly measures chance timing.

## Driver Artifact To Build Next

Build an upstream-shaped Apple private CDC-NCM module for `05ac:1902`.

Required properties:

```text
base: current kernel cdc_ncm source compatible with 6.17.0-14-generic
driver_info: apple_private_interface_info semantics
flags: FLAG_POINTTOPOINT | FLAG_NO_SETINT | FLAG_MULTI_PACKET | FLAG_ETHER | FLAG_SEND_ZLP
bind: cdc_ncm_bind
status: cdc_ncm_status
rx_fixup: cdc_ncm_rx_fixup
tx_fixup: cdc_ncm_tx_fixup
set_rx_mode: usbnet_cdc_update_filter
custom carrier manipulation: none
```

Build two variants only if needed:

```text
variant A: 05ac:1902 interface 0 only
variant B: 05ac:1902 interfaces 0 and 2
```

Variant A tests the fact that the Mac side currently exposes the usable direct
address on `en3` only. Variant B tests the exact upstream model, adapted from
`05ac:1905` to observed `05ac:1902`.

Offline build status:

```text
variant A built: cdc_ncm.apple1902-upstream-private-if0.ko
variant B built: cdc_ncm.apple1902-upstream-private-if0-if2.ko
```

Variant A should be tested first because it changes fewer variables from the
last known traffic-producing setup while replacing the local carrier hook with
upstream-shaped Apple-private behavior.

## Monitor Improvements Before Next Run

The PC monitor must show a readable live summary, not only write bulky logs.

Minimum live fields:

```text
timestamp
Apple USB present/absent and device number
direct interface name
direct interface link flags
direct interface IPv4
route to 10.77.0.2
neighbor state for 10.77.0.2
cdc_ncm/cdc_mbim loaded state
KDE Connect status
Bluetooth connected devices count
last matching kernel event
```

Detailed logs should still be written to files.

## Mac-Side Coordination

The Mac script should keep the same structured TSV/JSONL output. It should avoid
heavy `system_profiler` polling in the critical traffic window unless explicitly
testing whether heavy Mac USB inspection perturbs the link. The heavy snapshots
are useful outside the critical window; they are too noisy for live decisions.

Mac live fields that matter:

```text
timestamp
usb_ncm_a interface and status
usb_ncm_b interface and status
route to 10.77.0.1
ARP entry for 10.77.0.1
default LAN interface
KDE Connect status
Bluetooth status
last USB/AppleUSBNetworking event
```

## Traffic Test Structure

When the next driver artifact exists, the next traffic test should be one
coordinated run:

```text
1. Start PC monitor.
2. Start Mac monitor.
3. Unplug direct USB-C cable.
4. Load exactly one test module.
5. Replug direct USB-C cable.
6. Wait for stable interface name and stable Mac en3 route.
7. Assign PC IP only after stable name is present.
8. Verify direct route before ping.
9. Ping with interface binding and capture counters before/after.
10. Leave module loaded after test for inspection unless explicitly unloading.
```

No packet capture should be attempted unless it is run with enough privilege to
actually capture packets. Prior tcpdump attempts failed due permissions and are
not useful evidence.

## Stronger Harness Shape

The harness should be a state machine with hard gates:

```text
PREPARE -> DISCONNECT_CONFIRMED -> ARM_DRIVER -> AUTHORIZE_OR_CONNECT
-> BIND_AND_STABILIZE -> CONFIGURE_DIRECT_IP -> TRAFFIC_WINDOW
-> HOLD_OR_TEARDOWN
```

Each transition must print the exact condition it is waiting for and the exact
evidence that satisfied it. Any unexpected USB disconnect, unexpected driver
autoload, route fallback, or interface disappearance should stop the traffic
window and preserve evidence instead of continuing.

The harness should not pretend to manually perform USB enumeration. The kernel
USB core and xHCI host controller own that layer. The harness controls the
surrounding gates: authorization, module binding, network management, route
selection, traffic injection, and teardown.

## Pass/Fail Criteria

Pass requires all of:

```text
no USB disconnect during 60 seconds after traffic begins
PC route to 10.77.0.2 remains on the Apple NCM interface
Mac route to 10.77.0.1 remains on en3
ARP/neighbor entries are present on both sides
ping succeeds without interface disappearance
cdc_mbim remains unloaded during the controlled test
```

Fail is any of:

```text
USB disconnect/re-enumeration on PC
Mac usb_ncm_a disappears
route falls back to LAN interface
interface loses IP due re-enumeration
cdc_mbim autoloads during controlled test
```
