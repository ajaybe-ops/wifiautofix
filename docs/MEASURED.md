# Measured, not claimed

This is the record behind the numbers in the README. It is one Windows laptop
on one home connection, captured while building the tool. It is not a benchmark
of WiFiAutoFix and it is not a promise about your machine.

Identifiers are redacted: no SSID, BSSID, MAC address or hostname appears here.

## The machine

| Item | Value |
| --- | --- |
| Adapter | Realtek RTL8852BE WiFi 6 802.11ax PCIe Adapter |
| Driver | 6001.15.123.362 (2026-07-17), Realtek Semiconductor Corp. |
| Connection | 2.4 GHz, 802.11n, channel 1, 20 MHz, 2x2 |
| Link rate | 130 Mbps |
| Signal | 67-80%, RSSI -68 to -73 dBm |
| Router | Genexis CPE on BSNL (AS9829), 2.4 GHz only, no 5 GHz SSID broadcast |
| Laptop state | On battery at 26%, Balanced power plan |
| Adapter counters | 0 outbound discards, 0 packet errors |

## 1. Baseline, before anything was touched

```text
ping 192.168.1.1  -> 12/12 replies, min 2 ms, avg 2.5 ms, max 4 ms, jitter 0.6 ms
ping 1.1.1.1      -> 12/12 replies, min 20 ms, avg 21.6 ms
download (Cloudflare 20 MB, 45 s cap) -> 0.9 Mbps
download (sequential 10 MB runs)      -> 0.25, 0.35, 0.97 Mbps
upload   (Cloudflare 3 MB)            -> 14.4 Mbps
```

Four parallel downloads summed to **0.32 Mbps**, so this was not a
per-connection limit. The idle radio was healthy (130 Mbps link, 2-4 ms to the
gateway) while the downlink was not.

Under load, the queue collapsed:

```text
gateway ping during a download : 173, 76, 171, 64, 162, 153, 251, 142, 101 ms
1.1.1.1 ping during a download : 116, 161, 142, 96, 114, 149, 82, 158 ms
```

An earlier run was worse still: gateway 1632-3016 ms, and 1.1.1.1 up to 1615 ms.

## 2. What each attempted change actually did

| Change | Result | Kept? |
| --- | --- | --- |
| Wi-Fi disconnect + reconnect | 0.5 Mbps -> **4.43 Mbps** | Yes |
| DNS to 1.1.1.1 / 8.8.8.8 | Resolution 240-730 ms -> **124-273 ms** | Yes |
| Channel width 20 MHz -> 40 MHz | Link 130 -> 270 Mbps, but throughput fell to **~0.2 Mbps** at -71 dBm | **No, reverted** |
| 4 parallel flows | 2.72 Mbps total, so a shared bottleneck | Measurement only |
| MTU probing | 1472-byte payload failed, 1444 passed; MTU left at 1500 | No change |

The 40 MHz result is the reason the tool refuses to widen the channel: link
rate is a negotiation, not a speed guarantee, and a wider channel at weak
signal spends more time on retries.

## 3. Final state after the local fixes

```text
connection : 2.4 GHz, channel 1, 802.11n, 130 Mbps, -71 dBm
download   : 4.1 Mbps (Cloudflare) / 4.97 Mbps (OVH)
upload     : 17 Mbps
gateway    : 4 ms average when idle
```

The asymmetry (4 down, 17 up) with a clean idle link is what pointed at the
line rather than the radio.

## 4. What diagnose mode printed

Two runs on the same machine, minutes apart, show why the verdict is based on
live measurements rather than a stored profile:

```text
run 1: gateway 4 ms,   8.8.8.8 21 ms, 9.11 Mbps down, 17.18 Mbps up
       -> Likely ISP issue

run 2: gateway 120 ms, 8.8.8.8 21 ms, 5.15 Mbps down, 18.88 Mbps up
       -> Likely router/WiFi issue
```

The gateway ping moved from 4 ms to 120 ms between runs with nothing else
changed, which matches the stalling the user reported. Both verdicts were
correct about what looked wrong at that moment.

## 5. What did not get fixed

No local setting raised the downlink. The remaining explanations, in order of
likelihood, were:

1. the line or plan on the ISP side (asymmetric 4 down / 17 up);
2. the CPE's own Wi-Fi transmit path on 2.4 GHz only;
3. the local hop, which is intermittently slow under load.

Checks left open at the time: compare a phone on the same Wi-Fi, log into the
CPE, and power-cycle it. WiFiAutoFix can do none of these for you, and its
diagnosis says so instead of claiming a win.

## Reproducing

```powershell
# the same measurements, without changing anything
powershell -ExecutionPolicy Bypass -File .\WiFiAutoFix.ps1 -Diagnose

# link state
netsh wlan show interfaces

# latency under load: start a download, then ping the gateway
ping -n 10 192.168.1.1
```
