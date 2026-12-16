============================================================
 WiFiAutoFix
 Common Windows Wi-Fi fixes, applied for real
============================================================

This folder contains four files:

  WiFiAutoFix.ps1         the tool (applies the fixes / runs the check)
  Install-AutoRun.bat     sets the tool to run at every sign-in
  Uninstall-AutoRun.bat   removes that automatic start-up
  README.txt              this file

Keep all four files in the same folder. Nothing is downloaded from
the internet and no driver is installed or removed.


------------------------------------------------------------
 WHAT IT DOES - five fixes
------------------------------------------------------------

Wi-Fi slows down for a few common reasons. This tool applies the
usual fixes for them, in this order:

1. Stops Windows from switching the Wi-Fi radio off to save power.
   It runs Disable-NetAdapterPowerManagement and, where the driver
   supports it, sets the driver's own power-saving value to 0.
   Power saving is the most common cause of an adapter that is
   connected but very slow, or that stalls for a second at a time.

2. Tells the adapter to prefer the 5 GHz band, so Windows picks the
   faster network when both 2.4 GHz and 5 GHz are available.
   If the adapter has no such option, this step is skipped.

3. Sets the wireless mode (for example "2.4G Wireless Mode" and
   "5G Wireless Mode") to the newest standard the adapter supports.
   That allows 802.11n / ac / ax instead of an older mode.
   If the adapter has no such option, this step is skipped.

4. Resets the network stack:
      netsh winsock reset
      netsh int ip reset
      ipconfig /flushdns
   This clears damaged socket and IP state, which happens after VPN
   use, malware, driver crashes or a bad update.

5. Restarts the Wi-Fi adapter so the changes above take effect.

Every step is wrapped in error handling. If something fails or is
not supported by your hardware, the tool prints [FAIL] or [SKIP]
with the reason and carries on with the next step. It never
disables the adapter permanently and never removes a driver.


------------------------------------------------------------
 WHAT YOU WILL SEE
------------------------------------------------------------

Each action prints one line:

  [OK]    the change was made
  [SKIP]  not supported on this hardware, or nothing to do
  [FAIL]  the command returned an error (the reason is printed)

At the end you get a summary listing what was applied and what was
skipped, plus a reminder that a reboot may be needed.


------------------------------------------------------------
 RUN IT ONCE
------------------------------------------------------------

Windows does not run a .ps1 file on a double-click - it opens it in
Notepad instead. So use one of these:

  A) File Explorer
     1. Open this folder.
     2. Right-click WiFiAutoFix.ps1.
     3. Choose "Run with PowerShell".
     4. Windows asks for administrator rights - click "Yes".
     5. The script applies the fixes and shows a summary.
     6. Press Enter to close the window.

  B) Command line (same result)
     Open PowerShell in this folder and run:

       powershell -ExecutionPolicy Bypass -File .\WiFiAutoFix.ps1

The tool asks for administrator rights itself, so you do not have to
start PowerShell as administrator first.

Your Wi-Fi drops for a few seconds while the adapter restarts, then
reconnects on its own. Save your work first if that matters.


------------------------------------------------------------
 CHECK FIRST WITHOUT CHANGING ANYTHING
------------------------------------------------------------

Diagnose mode measures your connection and changes nothing at all.
It reports the Wi-Fi link, ping to your router and to the internet,
a download speed test, and an upload comparison, then prints one
verdict:

  Likely laptop issue         the radio and latency are healthy but
                              throughput is low, so something on this
                              PC or its driver is limiting it
  Likely router/WiFi issue    the local link is already unhealthy
                              (weak signal, packet loss, high ping to
                              the router)
  Likely ISP issue            the link is healthy but the connection
                              to the internet is not
  Looks OK                    speed and latency are both reasonable

Run it with:

  powershell -ExecutionPolicy Bypass -File .\WiFiAutoFix.ps1 -Diagnose

Diagnose mode does not need administrator rights.


------------------------------------------------------------
 MAKE IT RUN AT EVERY SIGN-IN
------------------------------------------------------------

Double-click:

  Install-AutoRun.bat

It asks for administrator rights, creates a Windows Scheduled Task
named "WiFiAutoFix", and shows you the task so you can confirm it.
The task runs the script once at every sign-in, hidden and with
highest privileges.

Check it any time with:

  schtasks /Query /TN WiFiAutoFix

Note: this runs at sign-in, not at every "restart" in the technical
sense, which in practice is the same thing for a normal laptop.


------------------------------------------------------------
 UNDO THE AUTOMATIC START-UP
------------------------------------------------------------

Double-click:

  Uninstall-AutoRun.bat

It deletes the scheduled task and confirms. From then on the tool
only runs when you start it yourself.

This does not undo the Wi-Fi settings that were already applied.
If you want to change those back, open Windows Settings:
  Settings > Network & internet > Wi-Fi
  > Hardware properties, and change the adapter options there,
  or use Device Manager > Network adapters > your Wi-Fi adapter
  > Properties > Advanced.


------------------------------------------------------------
 HONEST LIMITS
------------------------------------------------------------

This tool applies the most common fixes. Results vary depending on
your hardware and ISP. It does not guarantee a speed boost, and any
tool that promises one is guessing.

These are local Windows fixes. They cannot:
  - raise the speed your internet provider gives you
  - fix a line that is throttled, congested or capped
  - create a 5 GHz network that the router does not broadcast
  - compensate for distance, walls or interference

Typical reasons a connection stays slow after this tool runs:

  * The plan or the line itself is slow. Compare the download number
    in diagnose mode with the speed you pay for. Run the same test on
    a phone on the same Wi-Fi: if the phone is equally slow, the limit
    is the router or the provider, not the laptop.
  * Only 2.4 GHz is available. If the router does not broadcast 5 GHz,
    the "prefer 5 GHz" step cannot help. 2.4 GHz is also crowded by
    neighbours, Bluetooth and microwaves - try channel 1, 6 or 11.
  * Weak signal. Below about -75 dBm you lose speed no matter what
    Windows is set to. Move closer to the router, or use Ethernet.
  * Something else is using the connection: cloud sync, updates,
    video calls, game downloads, many browser tabs.
  * The router needs a power cycle. Unplug it for 30 seconds.

If the connection is still slow, run diagnose mode and read the
verdict line - it tells you which of the three sides to look at.


------------------------------------------------------------
 SAFETY
------------------------------------------------------------

  - No driver is removed, replaced or installed.
  - The Wi-Fi adapter is restarted, never permanently disabled.
  - Nothing is downloaded from third-party sites.
  - Every command is wrapped in error handling and the script keeps
    going after a failure.
  - Diagnose mode makes no changes at all.

The only lasting changes are Windows settings that you can see and
change yourself in Device Manager or Settings, plus one scheduled
task that Uninstall-AutoRun.bat removes.
