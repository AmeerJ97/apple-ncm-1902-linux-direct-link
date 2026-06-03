# Upstream Apple CDC-NCM Research

Last updated: 2026-06-03.

## Primary Sources

- Linux netdev patch: <https://www.spinics.net/lists/kernel/msg6179129.html>
- Review reply: <https://www.spinics.net/lists/kernel/msg6182350.html>
- Patchwork bot acceptance: <https://www.spinics.net/lists/kernel/msg6182915.html>
- Current `cdc_ncm.c` in the Linux tree: <https://raw.githubusercontent.com/torvalds/linux/master/drivers/net/usb/cdc_ncm.c>

## Upstream Design

The accepted upstream patch is:

```text
[PATCH net-next] net: usb: cdc_ncm: add Apple Mac USB-C direct networking quirk
accepted as a5148bc2fa27 in netdev/net.git
```

The patch states that Apple Silicon Macs expose two CDC-NCM private data
interfaces over USB-C. Both lack an interrupt status endpoint. The stock generic
CDC-NCM match uses `cdc_ncm_info`, which carries `FLAG_LINK_INTR`; that path
expects an interrupt endpoint and fails bind when the endpoint is absent.

Upstream does not add a new carrier-management path. It maps the Mac interfaces
to the existing Apple private CDC-NCM driver info:

```c
static const struct driver_info apple_private_interface_info = {
        .description = "CDC NCM (Apple Private)",
        .flags = FLAG_POINTTOPOINT | FLAG_NO_SETINT | FLAG_MULTI_PACKET
                | FLAG_ETHER | FLAG_SEND_ZLP,
        .bind = cdc_ncm_bind,
        .unbind = cdc_ncm_unbind,
        .manage_power = usbnet_manage_power,
        .status = cdc_ncm_status,
        .rx_fixup = cdc_ncm_rx_fixup,
        .tx_fixup = cdc_ncm_tx_fixup,
        .set_rx_mode = usbnet_cdc_update_filter,
};
```

The accepted ID-table entries are exact interface-number matches:

```c
{ USB_DEVICE_INTERFACE_NUMBER(0x05ac, 0x1905, 0),
        .driver_info = (unsigned long)&apple_private_interface_info,
},
{ USB_DEVICE_INTERFACE_NUMBER(0x05ac, 0x1905, 2),
        .driver_info = (unsigned long)&apple_private_interface_info,
},
```

For this PC/Mac pair, the observed product ID is `05ac:1902`, not `05ac:1905`.
The local equivalent should therefore be treated as an adaptation of upstream's
exact-interface-number Apple-private mapping for `05ac:1902`.

## Difference From Current Local Test Modules

The local test source currently contains a custom Apple path:

```text
cdc_ncm_apple_bind()
cdc_ncm_apple_open()
apple_ncm_info
```

That path explicitly manipulates carrier:

```text
carrier left off until ndo_open
carrier enabled during ndo_open
```

The accepted upstream patch does not do that. It relies on normal `cdc_ncm_bind`
plus `apple_private_interface_info`, whose key distinction is the absence of
`FLAG_LINK_INTR`.

## Consequence

The next driver experiment should not be another timing tweak to
`carrier-on-open`. The next driver artifact should be an upstream-shaped
`05ac:1902` module variant:

```text
05ac:1902 interface 0 -> apple_private_interface_info
05ac:1902 interface 2 -> apple_private_interface_info, or deliberately omitted
                       only when testing the single-interface hypothesis
no custom cdc_ncm_apple_open()
no custom netif_carrier_on() timing
no generic 05ac:1902 class match ahead of exact interface-number matches
no cdc_mbim autoload during controlled tests
```

The single-interface and dual-interface variants are separate hypotheses:

- single-interface: avoid probing Mac NCM function B while the Mac only shows
  active `en3`/`10.77.0.2`.
- dual-interface: match upstream exactly, except for observed product ID
  `05ac:1902`.
