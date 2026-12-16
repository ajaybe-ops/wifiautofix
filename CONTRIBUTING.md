# Contributing

Small project, small rules. Everything below is enforced by CI or by the test
suite, so run the same two commands before opening a pull request.

## Setup

```powershell
Install-Module Pester -RequiredVersion 5.7.1 -Force -Scope CurrentUser -SkipPublisherCheck
Install-Module PSScriptAnalyzer -Force -Scope CurrentUser
```

## Before you push

```powershell
Invoke-ScriptAnalyzer -Path .\WiFiAutoFix.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
Invoke-Pester -Path .\tests -Output Detailed
```

Both must be clean: no analyzer findings, no failing tests. CI runs the same
two commands on `windows-latest` under Windows PowerShell 5.1 and PowerShell 7.

## Conventions

- **Windows PowerShell 5.1 first.** No ternary operators, no `??`, no
  `-Parallel`, nothing that only exists in PowerShell 7.
- **ASCII only** in the four shipped files. `cmd.exe` code pages will mangle
  anything else, and `README.txt` is read in Notepad.
- **CRLF** line endings in `.ps1`, `.bat` and `.txt`.
- **One status line per action**, always `[OK]`, `[SKIP]`, `[FAIL]` or `[INFO]`.
- **Never let a failure abort the run.** New commands go inside `try/catch`,
  print `[FAIL]` with the exception message, and let the next step continue.
- **Do not hard-code driver values.** Read `ValidDisplayValues` and choose from
  what the adapter reports; if nothing matches, `[SKIP]` with a reason.
- **No new network calls** unless they are part of the speed test, and never to
  a host other than `speed.cloudflare.com`.

## Tests

The suite reads the tool's function definitions through the PowerShell AST
instead of running the script, so tests never touch a real adapter and never
need administrator rights. Add a test for anything that can be checked without
touching hardware: parsing, safety guarantees, ranking helpers, batch-file
contracts and documentation promises.

## Adding a fix

1. Add the step to `WiFiAutoFix.ps1` with its own `Show-Header` block.
2. Wrap the command in `try/catch` and report `[OK]` or `[SKIP]` with a reason.
3. Record it with `Add-Applied` or `Add-Skipped` so the summary stays truthful.
4. Add or update the corresponding section in `README.txt` and `README.md`.
5. Add a test that asserts the command is present and that diagnose mode is
   still read-only.

New steps that require a reboot, remove a driver or disable the adapter are out
of scope.
