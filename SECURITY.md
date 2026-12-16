# Security

## What this tool does on your machine

WiFiAutoFix is a local script that you run yourself. When you run it in fix
mode it asks for administrator rights and then:

- reads and writes Wi-Fi adapter advanced properties through `Set-NetAdapterAdvancedProperty`;
- writes one driver power-saving registry value (`LpsEn`) when the driver exposes it;
- runs `netsh winsock reset`, `netsh int ip reset` and `ipconfig /flushdns`;
- restarts the Wi-Fi adapter with `Restart-NetAdapter`;
- optionally creates a scheduled task named `WiFiAutoFix` if you run
  `Install-AutoRun.bat`.

Diagnose mode changes nothing and does not need administrator rights.

## Network access

The only outbound request is the speed test:

- `GET https://speed.cloudflare.com/__down?bytes=...` for the download measurement
- `POST https://speed.cloudflare.com/__up` for the upload comparison
- ICMP `ping` to your default gateway and to `8.8.8.8`

There is no telemetry, no update check and no third-party download. You can
verify this yourself: the tool's only URL is `speed.cloudflare.com`, and a test
in `tests/WiFiAutoFix.Tests.ps1` fails if another host is added.

## What it never does

- removes, replaces or installs a driver (`pnputil`, `dism`, driver packages);
- disables or removes a network adapter permanently;
- changes firewall rules, hosts file entries or proxy settings;
- sends data anywhere other than the speed-test endpoints above.

## Running it safely

Read the script before running it as administrator, as you should with any
script from the internet. It is about 780 lines, plain PowerShell, no encoded
commands, no download-and-execute, and no `Invoke-Expression` on remote content.

## Reporting a problem

Open an issue at <https://github.com/ajaybe-ops/wifiautofix/issues> with:

- Windows version and build;
- adapter name and driver version (`Get-NetAdapter -Name "<name>" | Format-List`);
- the exact status lines the script printed.

Please do not paste your SSID, BSSID, IP address or MAC address into an issue.
