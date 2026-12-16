# Changelog

All notable changes are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-12-16

### Added

- `WiFiAutoFix.ps1` with six steps: adapter power saving, preferred band,
  highest supported 802.11 mode, network stack reset, adapter restart and a
  summary of what was applied and skipped.
- Self-elevation through `Start-Process -Verb RunAs`, with no elevation needed
  for read-only diagnosis.
- `-Diagnose` mode: link state, ping to the gateway and to `8.8.8.8`, a timed
  10 MB Cloudflare download, a 2 MB upload for comparison, and one of four
  verdicts.
- `Install-AutoRun.bat` and `Uninstall-AutoRun.bat` for the `WiFiAutoFix`
  sign-in task, both self-elevating.
- `README.txt` shipped inside the folder, covering the five fixes, the
  one-time run, the automatic run and the undo.
- 51 Pester tests, a PSScriptAnalyzer configuration and a CI workflow that runs
  both on Windows PowerShell 5.1 and PowerShell 7.

### Notes

- Driver settings are discovered from the adapter's own valid values instead of
  being hard-coded, so unsupported properties are reported and skipped rather
  than forced.
- Channel width is deliberately left untouched: 40 MHz measured worse than
  20 MHz at -71 dBm on the reference machine.

[1.0.0]: https://github.com/ajaybe-ops/wifiautofix/releases/tag/v1.0.0
