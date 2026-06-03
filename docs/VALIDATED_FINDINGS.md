# Validated Findings

Last updated: 2026-06-03

## Share Path

The PC-side Samba export named `networkshare` is intended to point at:

```text
/home/networkshare
```

Operational constraint:

```text
/home/networkshare is on the PC root filesystem.
Do not bulk-copy the old share tree into it.
Only current handoff files should live there.
Large/offloaded share data remains under staging storage.
```

## Hardware Link Identity

Observed Linux USB device:

```text
Bus 002 Device <n>: ID 05ac:1902 Apple, Inc. MacBook Pro
```

Observed link:

```text
SuperSpeed Plus Gen 2x1
speed: 10000
```

The PC did not expose a Thunderbolt/USB4 domain for this connection during the
investigation. The practical path under test is USB CDC-NCM, not Thunderbolt
Bridge.

## Raw USB Stability

Test: unload/block `cdc_ncm` and `cdc_mbim`, plug the Mac, and watch for 60s.

Result:

```text
RAW-NO-CDC-NCM ran 60s
Apple 05ac:1902 appeared once
No USB disconnect during the 60s watch
No NCM interfaces created
```

Interpretation:

```text
The raw USB cable/device connection is stable when Linux does not bind
cdc_ncm/cdc_mbim.
```

## Stock Driver Behavior

Stock Linux `cdc_ncm` repeatedly failed to bind Apple NCM control interfaces:

```text
cdc_ncm 2-3:1.0: bind() failure
cdc_ncm 2-3:1.2: bind() failure
```

Descriptor evidence showed Apple NCM control interfaces with no interrupt
endpoint and data endpoints on alternate setting 1.

## Patched Driver Behavior: Forced Carrier

A patched Apple-NCM `cdc_ncm` module can register a network interface:

```text
cdc_ncm 2-3:1.0: Apple NCM quirk: no interrupt endpoint, assuming link up
cdc_ncm 2-3:1.0 usb0: register 'cdc_ncm' ... Apple Mac USB NCM
```

However, clean tests with `cdc_mbim` blocked and only Apple interface `1.0`
matched still show repeated USB device resets:

```text
cdc_ncm 2-3:1.0 register
usb 2-3: USB disconnect
cdc_ncm 2-3:1.0 unregister
usb 2-3: new SuperSpeed Plus Gen 2x1 USB device
```

Interpretation before carrier isolation:

```text
The repeated disconnect/reconnect loop is triggered by the patched cdc_ncm
driver path, not by raw USB presence, cdc_mbim, second-interface binding, or
static IP assignment.
```

## Patched Driver Behavior: Carrier-Off Variant

Test: Apple `05ac:1902` interface `1.0` only, no generic fallback, `cdc_mbim`
blocked, and no forced `netif_carrier_on()` during bind.

Observed output:

```text
watch_label=PATCHED-IF0-NOGENERIC
watch_start=2026-06-02 22:55:43

== PATCHED-IF0-NOGENERIC: USB/NCM events ==
Jun 02 22:55:46 host kernel: cdc_ncm 2-3:1.0 enx22424faf9235: renamed from usb0

== PATCHED-IF0-NOGENERIC: modules ==
cdc_ncm                45056  0
cdc_ether              24576  1 cdc_ncm
usbnet                 61440  2 cdc_ncm,cdc_ether
mii                    20480  1 usbnet

== PATCHED-IF0-NOGENERIC: current links ==
enx22424faf9235  DOWN  22:42:4f:af:92:35 <NO-CARRIER,BROADCAST,MULTICAST,UP>
```

Result:

```text
The carrier-off variant stayed present for the 60-second watch.
No USB disconnect occurred.
cdc_mbim did not load.
Only one NCM network interface appeared.
The interface remained NO-CARRIER and has not yet been proven usable for IP.
```

Repeat validation on 2026-06-03 after fixing the test script dependency check:

```text
watch_label=PATCHED-IF0-NOGENERIC
watch_start=2026-06-03 06:31:11

== PATCHED-IF0-NOGENERIC: USB/NCM events ==
Jun 03 06:31:14 host kernel: cdc_ncm 2-3:1.0 enx22424faf9235: renamed from usb0

== PATCHED-IF0-NOGENERIC: modules ==
cdc_ncm                45056  0
cdc_ether              24576  1 cdc_ncm
usbnet                 61440  2 cdc_ncm,cdc_ether
mii                    20480  1 usbnet

== PATCHED-IF0-NOGENERIC: current links ==
enx22424faf9235  DOWN  22:42:4f:af:92:35 <NO-CARRIER,BROADCAST,MULTICAST,UP>
```

Repeat result:

```text
The no-carrier variant again remained present for a 60-second watch.
The only matching kernel event during the watch was interface rename from usb0.
No USB disconnect/reconnect occurred.
The interface still stayed NO-CARRIER.
```

Updated interpretation:

```text
The USB reset loop is not caused by raw USB enumeration, cdc_mbim,
second-interface binding, or the basic patched cdc_ncm bind. It is associated
with the forced-carrier/link-up behavior or traffic that follows carrier-up.
```

## Carrier-Off Traffic Probe

Test: leave the carrier-off module loaded, assign `10.77.0.1/24` to
`enx22424faf9235`, route directly to the Mac at `10.77.0.2`, then ping.

Observed output:

```text
IFACE=enx22424faf9235
enx22424faf9235  DOWN  22:42:4f:af:92:35 <NO-CARRIER,BROADCAST,MULTICAST,UP>

== address and route ==
enx22424faf9235  DOWN  10.77.0.1/24
10.77.0.2 dev enx22424faf9235 src 10.77.0.1 uid 0
    cache

ping_start=2026-06-03 14:04:30
4 packets transmitted, 0 received, 100% packet loss

== kernel events during ping ==

== counters ==
RX:  bytes packets errors dropped  missed   mcast
         0       0      0       0       0       0
TX:  bytes packets errors dropped carrier collsns
         0       0      0      22       0       0

== neighbors ==
10.77.0.2 FAILED
```

Follow-up link inspection:

```text
598: enx22424faf9235: <NO-CARRIER,BROADCAST,MULTICAST,UP>
    minmtu 0 maxmtu 16000 parentbus usb parentdev 2-3:1.0

ethtool:
Speed: Unknown!
Duplex: Unknown! (255)
Auto-negotiation: off
Link detected: no
```

Result:

```text
The route is correct and points to the direct USB interface.
The ping did not trigger USB disconnect/reconnect.
No frames were transmitted; Linux dropped TX locally because the interface
remained NO-CARRIER.
```

Updated blocker:

```text
The remaining driver problem is carrier handling. The link must permit TX
without reintroducing the USB reset loop observed when carrier is forced on
during bind.
```

## Patched Driver Behavior: Carrier-On-Open Variant

Test: load `cdc_ncm.apple1902-if0-nogeneric-carrier-on-open.ko`, block
automatic `cdc_ncm`/`cdc_mbim` modalias loading, bind Apple `05ac:1902`
interface `1.0`, assign `10.77.0.1/24` on the PC, and ping the Mac at
`10.77.0.2`.

Observed output:

```text
Bus 002 Device 068: ID 05ac:1902 Apple, Inc. MacBook Pro

IFACE=enx22424faf9235
enx22424faf9235  UP  22:42:4f:af:92:35 <BROADCAST,MULTICAST,UP,LOWER_UP>

== address and route ==
enx22424faf9235  UP  10.77.0.1/24
10.77.0.2 dev enx22424faf9235 src 10.77.0.1 uid 0
    cache

ping_start=2026-06-03 14:10:55
64 bytes from 10.77.0.2: icmp_seq=1 ttl=64 time=2.98 ms
64 bytes from 10.77.0.2: icmp_seq=2 ttl=64 time=1.57 ms
64 bytes from 10.77.0.2: icmp_seq=3 ttl=64 time=1.50 ms
64 bytes from 10.77.0.2: icmp_seq=4 ttl=64 time=1.47 ms

4 packets transmitted, 4 received, 0% packet loss
rtt min/avg/max/mdev = 1.468/1.879/2.981/0.637 ms

== kernel events during ping ==

== counters ==
RX:  bytes packets errors dropped  missed   mcast
     32513      93      0       0       0       0
TX:  bytes packets errors dropped carrier collsns
     16326      30      0       0       0       0

== neighbors ==
10.77.0.2 lladdr 22:42:4f:af:92:ca REACHABLE
```

Live follow-up inspection while the module was left loaded:

```text
enx22424faf9235  UP  22:42:4f:af:92:35 <BROADCAST,MULTICAST,UP,LOWER_UP>
enx22424faf9235  UP  10.77.0.1/24
10.77.0.2 dev enx22424faf9235 src 10.77.0.1 uid 1000
10.77.0.2 lladdr 22:42:4f:af:92:ca STALE
```

Repeat evidence shows this module is not stable enough to use as the current
solution.

Failure during a later traffic test:

```text
ping_start=2026-06-03 17:34:18
4 packets transmitted, 0 received, 100% packet loss

Jun 03 17:34:21 host kernel: usb 2-3: USB disconnect, device number 72
Jun 03 17:34:21 host kernel: usb 2-3: new SuperSpeed Plus Gen 2x1 USB device number 73 using xhci_hcd
Jun 03 17:34:30 host kernel: usb 2-3: USB disconnect, device number 73
Jun 03 17:34:30 host kernel: usb 2-3: new SuperSpeed Plus Gen 2x1 USB device number 74 using xhci_hcd
```

Dual-side monitored run:

```text
ping_start=2026-06-03 17:48:26
4 packets transmitted, 3 received, 25% packet loss

PC: Jun 03 17:48:38 host kernel: usb 2-3: USB disconnect, device number 76
Mac: 17:48:39 usb_ncm_a=none route_10_77_0_1_iface=en5
```

Interpretation:

```text
Carrier-on-open can pass direct USB-NCM traffic, but it is not repeatably
stable. The direct traffic window is real; the USB disconnect/re-enumeration
that follows is also real.
```

## Current Post-Test PC State

Targeted inspection after the 17:48 run showed:

```text
cdc_ncm loaded
cdc_mbim absent
/etc/modprobe.d/zz-codex-temp-block-apple-ncm-traffic-test.conf present
Bus 002 Device 078: ID 05ac:1902 Apple, Inc. MacBook Pro
enx22424faf9235 UP/LOWER_UP with no 10.77.0.1/24 address
route to 10.77.0.2 via 192.168.2.1 dev enp3s0
```

Interpretation:

```text
After re-enumeration, the Apple NCM interface may remain present and carrier-up,
but the direct IP address is gone and routing falls back to the LAN interface.
```

## Upstream Driver Research

Upstream Linux accepted `a5148bc2fa27`:

```text
net: usb: cdc_ncm: add Apple Mac USB-C direct networking quirk
```

The accepted patch maps Apple Mac CDC-NCM interfaces to existing
`apple_private_interface_info`, which removes `FLAG_LINK_INTR` and does not add
custom carrier timing. The upstream patch targets `05ac:1905`. This system
observes `05ac:1902`.

Validated implication:

```text
The next driver artifact should adapt upstream's Apple-private exact-interface
mapping to observed product ID 05ac:1902 instead of continuing to tune the
local carrier-on-open driver path.
```

Result:

```text
The carrier-on-open variant creates a working direct USB CDC-NCM IP link.
The PC can reach the Mac at 10.77.0.2 over enx22424faf9235.
No USB disconnect/reset events were observed during the ping.
TX/RX counters increased with zero errors and zero drops.
```

Repeat attempt on 2026-06-03 17:34 did not reproduce the successful ping:

```text
Bus 002 Device 072: ID 05ac:1902 Apple, Inc. MacBook Pro
enx22424faf9235  UP  10.77.0.1/24
10.77.0.2 dev enx22424faf9235 src 10.77.0.1 uid 0

ping_start=2026-06-03 17:34:18
4 packets transmitted, 0 received, 100% packet loss

== kernel events during ping ==
Jun 03 17:34:21 usb 2-3: USB disconnect, device number 72
Jun 03 17:34:21 cdc_ncm ... enx22424faf9235: unregister
Jun 03 17:34:21 usb 2-3: new SuperSpeed Plus Gen 2x1 USB device number 73
Jun 03 17:34:25 cdc_ncm ... carrier enabled during ndo_open
Jun 03 17:34:30 usb 2-3: USB disconnect, device number 73
Jun 03 17:34:30 cdc_ncm ... enx22424faf9235: unregister
Jun 03 17:34:30 usb 2-3: new SuperSpeed Plus Gen 2x1 USB device number 74
```

Interpretation of repeat attempt:

```text
Carrier-on-open is not repeatably stable. It can pass traffic in one controlled
window, but a later controlled run triggered USB re-enumeration during ping
itself. This means the next diagnostic step is simultaneous dual-side monitoring
before further driver conclusions or throughput testing.
```

Dual-side monitored run on 2026-06-03 17:48 showed a short successful traffic
window, followed by repeated USB-NCM disappearance/reappearance on both sides.

PC traffic-test output:

```text
IFACE=usb0
usb0  DOWN  22:42:4f:af:92:35 <BROADCAST,MULTICAST>

Assigning PC address 10.77.0.1/24 to usb0.
usb0  UP  10.77.0.1/24 fe80::2042:4fff:feaf:9235/64
10.77.0.2 dev usb0 src 10.77.0.1 uid 0

ping_start=2026-06-03 17:48:26
4 packets transmitted, 3 received, 25% packet loss

Jun 03 17:48:26 cdc_ncm ... carrier enabled during ndo_open
Jun 03 17:48:29 cdc_ncm ... enx22424faf9235: renamed from usb0 (while UP)
```

PC monitor correlation:

```text
17:48:20 device 75 enumerated, cdc_ncm registered usb0
17:48:25 device 75 disconnected
17:48:25 device 76 enumerated, cdc_ncm registered usb0
17:48:29 usb0 UP with 10.77.0.1/24, route to 10.77.0.2 via USB
17:48:29 usb0 renamed to enx22424faf9235 while UP
17:48:35 route still direct over enx22424faf9235
17:48:38 device 76 disconnected
17:48:38 device 77 enumerated
17:48:41 route fell back to enp3s0/router
17:48:43 device 77 disconnected
17:48:43 device 78 enumerated
17:48:47 device 78 renamed to enx22424faf9235
```

Mac monitor correlation:

```text
17:48:21 usb_ncm_a=none, route_10_77_0_1_iface=en5
17:48:24 usb_ncm_a=en3, route_10_77_0_1_iface=en3
17:48:35 usb_ncm_a=en3, route_10_77_0_1_iface=en3,
         arp_10_77_0_1=22:42:4f:af:92:35
17:48:37 usb_ncm_a=en3, route_10_77_0_1_iface=en3,
         arp_10_77_0_1=22:42:4f:af:92:35
17:48:39 usb_ncm_a=none, route_10_77_0_1_iface=en5
17:48:42 usb_ncm_a=en3, route_10_77_0_1_iface=en3
17:48:45 usb_ncm_a=none, route_10_77_0_1_iface=en5
17:48:47 usb_ncm_a=en3, route_10_77_0_1_iface=en3
```

Mac unified log around the same period:

```text
17:48:20 AppleUSBXDCI handleUSBReset:
         Speed 'Super Speed Plus (10 Gbps)' -> 'Unknown'
17:48:20 AppleUSBXDCI handleUSBConnectionDone:
         Speed 'Unknown' -> 'Super Speed Plus (10 Gbps)'
17:48:20 Port-USB-C@1 USB3 active YES
17:48:20 en3 link_on, AppleUSBNetworking configureDatagramSizeOnBSDInterface()
```

Interpretation of the dual-side run:

```text
The Mac saw the same direct-link interface flapping that the PC saw. The useful
window was real: Mac en3 routed to 10.77.0.1 and ARP resolved the PC USB MAC.
The failure was not just LAN/Bluetooth confusion. It was direct USB-NCM
detach/re-enumeration on both sides.

The PC script assigned 10.77.0.1/24 while the interface still had the transient
usb0 name, and udev renamed it while UP. Future runs should wait for the stable
enx22424faf9235 name before assigning IP or opening traffic.
```

Post-test state warning:

```text
After the traffic-test script ended and removed its temporary modprobe block,
the device disconnected/reconnected twice:

Jun 03 14:12:59 usb 2-3: USB disconnect, device number 68
Jun 03 14:12:59 usb 2-3: new SuperSpeed Plus Gen 2x1 USB device number 69
Jun 03 14:13:03 usbcore: registered new interface driver cdc_mbim
Jun 03 14:13:08 usb 2-3: USB disconnect, device number 69
Jun 03 14:13:08 usb 2-3: new SuperSpeed Plus Gen 2x1 USB device number 70
```

Current state after that re-enumeration:

```text
enx22424faf9235  UP  <BROADCAST,MULTICAST,UP,LOWER_UP>
no 10.77.0.1/24 address remained assigned
10.77.0.2 routed via enp3s0/router, not USB
cdc_mbim loaded and depends on cdc_ncm
```

Interpretation:

```text
Carrier-on-open is validated for one controlled ping window, but it is not yet
validated as a repeatable or stable operating state. Removing the temporary
cdc_mbim/cdc_ncm modalias block while the Mac remains connected allows cdc_mbim
to load and coincides with re-enumeration. A later run also re-enumerated during
the ping itself. Keep cdc_mbim blocked while leaving the patched cdc_ncm module
loaded, but do not proceed to throughput/SMB until dual-side timestamped
monitoring is in place.
```

Current validated direct-link status:

```text
Partially working path: USB CDC-NCM over Apple 05ac:1902, not Thunderbolt Bridge.
PC interface: enx22424faf9235, 10.77.0.1/24
Mac peer: 10.77.0.2, MAC 22:42:4f:af:92:ca
Best traffic-producing module so far: cdc_ncm.apple1902-if0-nogeneric-carrier-on-open.ko
Stability caveat: keep cdc_mbim blocked while using this test module.
```
