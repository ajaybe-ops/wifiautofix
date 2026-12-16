<p align="center">
  <img src="assets/logo.svg" width="72" height="72" alt="WiFiAutoFix" />
</p>

<h1 align="center">WiFiAutoFix</h1>

<p align="center">
  <strong>Applies the five Windows Wi-Fi fixes that actually change something.</strong><br />
  A PowerShell script, two batch files and a read-only diagnosis. No install, no dependencies, no telemetry.
</p>

<p align="center">
  <a href="https://github.com/ajaybe-ops/wifiautofix/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/ajaybe-ops/wifiautofix/actions/workflows/ci.yml/badge.svg" /></a>
  <img alt="Tests" src="https://img.shields.io/badge/tests-51_passing-34d399?style=flat-square" />
  <img alt="PowerShell" src="https://img.shields.io/badge/powershell-5.1_%7C_7-5391FE?style=flat-square&logo=powershell&logoColor=white" />
  <img alt="Platform" src="https://img.shields.io/badge/platform-windows-0078D6?style=flat-square&logo=windows&logoColor=white" />
  <img alt="Dependencies" src="https://img.shields.io/badge/dependencies-0-34d399?style=flat-square" />
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-a78bfa?style=flat-square" /></a>
</p>

```text
WiFiAutoFix - diagnose only (nothing will be changed)

--- Wi-Fi link ---
  Network        : <ssid>
  Band / channel : 2.4 GHz / 1 (802.11n)
  Link rate      : 130 Mbps
  Signal         : 67% (RSSI -71 dBm)

--- Latency ---
  Gateway 192.168.1.1 : avg 4 ms, max 5 ms, loss 0%
  8.8.8.8 (internet) : avg 21 ms, max 30 ms, loss 0%

--- Download (10 MB from Cloudflare) ---
  Downloaded 9.5 MB in 8.78 s = 9.11 Mbps

--- Upload (2 MB, for comparison) ---
  Uploaded 2 MB = 17.18 Mbps

--- Verdict ---
  Likely ISP issue
  - download is much slower than upload while latency is fine - typical of a line limit or throttling
```

---

## Why this exists

"Slow Wi-Fi" is usually three different problems wearing the same name: a radio that Windows is switching off to save power, an adapter stuck on an old 802.11 mode, or a line that simply is not delivering. Generic advice blurs them together, so you end up changing settings that were already correct and still have no idea which side is at fault.

WiFiAutoFix separates the two jobs:

1. **Fix** the things a local script can actually fix, and say `[SKIP]` with a reason when your hardware does not expose them.
2. **Measure** the rest, and print one verdict telling you whether to look at the laptop, the router or the ISP.

No speed guarantees are made anywhere in the output, and the diagnosis never changes a setting.

## The five fixes

| # | Fix | What it changes |
| --- | --- | --- |
| 1 | **Adapter power saving** | `Disable-NetAdapterPowerManagement -NoRestart`, plus the driver's own power-save registry value (`LpsEn`) set to `0` when it exists |
| 2 | **Prefer 5 GHz** | The adapter's `Preferred Band` value, chosen from the values that driver actually reports |
| 3 | **Highest 802.11 mode** | `2.4G Wireless Mode` / `5G Wireless Mode` (or `802.11n/ac/ax Wireless Mode`), ranked `ax > ac > n > g > b` |
| 4 | **Network stack reset** | `netsh winsock reset`, `netsh int ip reset`, `ipconfig /flushdns`, in that order |
| 5 | **Adapter restart** | `Restart-NetAdapter -Confirm:$false`, then a 5 second wait and a status check |

Every action prints exactly one line:

```text
[OK]    the change was made
[SKIP]  not supported by this hardware, or nothing to do
[FAIL]  the command returned an error, with the reason, and the run continues
```

A missing `Preferred Band` property is a `[SKIP]`, not a crash. On a Realtek RTL8852BE, for example, there is no single `802.11n/ac/ax Wireless Mode` property at all: the driver exposes one mode per band, and the script finds them by name instead of assuming.

## Diagnose mode

`-Diagnose` is read-only. It measures the link, the local hop and the internet, then prints one of four verdicts:

| Verdict | What it means |
| --- | --- |
| `Likely laptop issue` | Radio and latency are healthy but throughput is low, and download is not outweighed by upload - something on this PC or its driver is limiting it |
| `Likely router/WiFi issue` | The local hop is already unhealthy: weak RSSI, low link rate, loss or high ping to the gateway |
| `Likely ISP issue` | The local link is fine, but the internet path is not: loss, high latency, or a strongly asymmetric download |
| `Looks OK` | Throughput and latency are both reasonable |

It uses `Invoke-WebRequest` against `https://speed.cloudflare.com/__down?bytes=10000000`, `ping` to `8.8.8.8` and to the default gateway, and a small upload for comparison.

## Run it

Windows does not execute a `.ps1` on a double-click, so pick one:

```text
1. One-time run
   Right-click WiFiAutoFix.ps1  ->  "Run with PowerShell"
   Approve the UAC prompt. The script elevates itself.

2. Command line

   powershell -ExecutionPolicy Bypass -File .\WiFiAutoFix.ps1
   powershell -ExecutionPolicy Bypass -File .\WiFiAutoFix.ps1 -Diagnose
```

**Automatic run at sign-in:** double-click `Install-AutoRun.bat`. It elevates, creates the scheduled task `WiFiAutoFix` (`/SC ONLOGON /RL HIGHEST`), and prints `schtasks /Query /TN WiFiAutoFix` so you can see it.

**Undo:** double-click `Uninstall-AutoRun.bat`. It deletes the task and confirms. Wi-Fi settings already applied are left alone.

## What it will not do

- It will not raise the speed your ISP gives you. Diagnose mode exists to tell you when that is the problem.
- It will not create a 5 GHz network your router does not broadcast. On a 2.4 GHz-only CPE the "prefer 5 GHz" step is a no-op.
- It will not remove, replace or install a driver, and it will not leave the adapter disabled.
- It will not download anything except the speed-test file from `speed.cloudflare.com`.
- It will not promise a speed boost. Widening the channel from 20 MHz to 40 MHz is the classic "more is faster" trap: on one machine it moved the link rate from 130 to 270 Mbps and dropped real throughput to about 0.2 Mbps, so the script leaves channel width alone. See [docs/MEASURED.md](docs/MEASURED.md).

## Measured, not claimed

[`docs/MEASURED.md`](docs/MEASURED.md) records the whole session behind this tool on one Windows laptop: link state, throughput, latency under load, what each change did, and what was reverted. Short version:

| Measurement | Before | After reconnect | After the tool's local fixes |
| --- | --- | --- | --- |
| Download | 0.25 - 0.97 Mbps | 4.4 Mbps | 4 - 9 Mbps |
| Upload | 14.4 Mbps | 15 Mbps | 17 - 19 Mbps |
| Gateway ping (idle) | 4 ms | 6 ms | 3 - 4 ms, but 120 ms on one run |
| Verdict | - | - | ISP / router, still not the laptop |

The honest conclusion from that machine: the radio was fine, the downlink was not, and no local setting fixed it. The tool's job was to prove that quickly instead of guessing.

## Safety model

| Risk | How it is handled |
| --- | --- |
| Needs admin | Self-elevates with `Start-Process -Verb RunAs`; diagnose mode runs without admin |
| A step fails | Every command is wrapped in `try/catch`; `[FAIL]` prints the reason and the next step still runs |
| Adapter disappears | Only `Restart-NetAdapter` is used, never `Disable-NetAdapter` or `Remove-NetAdapter` |
| Driver damage | No `pnputil`, no driver package operations, no `dism` |
| Telemetry | None. The only network access is the speed test |
| Runaway task | One scheduled task, removable with `Uninstall-AutoRun.bat`, and it runs once at sign-in rather than on a timer |

## Repository layout

```text
WiFiAutoFix.ps1         the tool (fix mode + -Diagnose)
Install-AutoRun.bat     creates the sign-in task
Uninstall-AutoRun.bat   removes it
README.txt              the plain-English guide that ships with the four files
tests/                  51 Pester tests, no admin and no network required
docs/MEASURED.md        the measurement log behind the claims
.github/workflows/ci.yml  analyzer + tests on PowerShell 5.1 and 7
```

The four shipped files are deliberately flat: copy the folder anywhere and the batch files still find the script with `%~dp0`.

## Development

```powershell
# analyzer (settings exclude the Write-Host rule on purpose: this is a console tool)
Invoke-ScriptAnalyzer -Path .\WiFiAutoFix.ps1 -Settings .\PSScriptAnalyzerSettings.psd1

# tests
Invoke-Pester -Path .\tests -Output Detailed
```

CI runs both on `windows-latest`, under Windows PowerShell 5.1 and PowerShell 7. The tests load the tool's function definitions through the PowerShell AST instead of executing the script, so they never touch a real adapter.

## Compatibility

- Windows 10 or 11, x64 or ARM64.
- Windows PowerShell 5.1 (in the box) or PowerShell 7.
- Any 802.11 adapter that exposes the standard `NetAdapter` cmdlets. Steps that your driver does not support are reported and skipped.

## License

MIT. See [LICENSE](LICENSE).
