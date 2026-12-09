<#
  Optimize-Drivers.ps1 - check drivers, then update and tidy them safely.
  Run as Administrator (or double-click Run-DriverOptimizer.bat).
  Creates a System Restore point FIRST so anything can be rolled back.
  Phase 1 CHECK : devices with errors, missing drivers, old drivers, driver-store clutter.
  Phase 2 FIX   : rescan hardware, fetch and install driver updates from Windows Update (you approve the list),
                  remove OLD unused duplicate driver packages (never one that's in use).
#>
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Host "Run PowerShell as Administrator." -ForegroundColor Red; exit 1 }
$desk=[Environment]::GetFolderPath('Desktop'); $stamp="{0:yyyy-MM-dd_HHmm}" -f (Get-Date)
Start-Transcript -Path (Join-Path $desk "Driver-Optimizer-$stamp.txt") | Out-Null
function Section($t){ Write-Host "`n==================== $t ====================" -ForegroundColor Cyan }

Section "Safety: System Restore point"
try { Enable-ComputerRestore -Drive "C:\" -ErrorAction SilentlyContinue
  Checkpoint-Computer -Description "Before driver optimizer $stamp" -RestorePointType MODIFY_SETTINGS -ErrorAction Stop; "Restore point created." }
catch { Write-Host "Couldn't create a restore point ($($_.Exception.Message)). Windows allows one per 24 h." -ForegroundColor Yellow
  if ((Read-Host "Continue anyway? [y/N]") -ne 'y') { Stop-Transcript | Out-Null; exit } }

Section "PHASE 1 - CHECK: devices with problems"
$bad = Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 }
if ($bad) { $bad | Select Name, @{n='Error';e={$_.ConfigManagerErrorCode}}, DeviceID | Format-Table -AutoSize -Wrap
  "(Error 28 = no driver, 10 = can't start, 43 = device reported a problem, 22 = disabled)" } else { "All devices working." }

Section "Oldest drivers in use"
Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DriverDate -and $_.DeviceName -and $_.DriverProviderName -ne 'Microsoft' } |
  Sort DriverDate | Select -First 15 DeviceName, DriverProviderName, DriverVersion, @{n='Date';e={$_.DriverDate.ToString('yyyy-MM-dd')}} | Format-Table -AutoSize -Wrap

Section "Driver store clutter"
$pkgs = pnputil /enum-drivers | Out-String
$entries = ($pkgs -split "(?=Published Name)") | Where-Object { $_ -match 'Published Name' } | ForEach-Object {
  [pscustomobject]@{ Inf = [regex]::Match($_,'Published Name:\s+(\S+)').Groups[1].Value
    Original = [regex]::Match($_,'Original Name:\s+(\S+)').Groups[1].Value
    Provider = [regex]::Match($_,'Provider Name:\s+(.+)').Groups[1].Value.Trim()
    Version  = [regex]::Match($_,'Driver Version:\s+\S+\s+(\S+)').Groups[1].Value } }
$dupes = $entries | Group-Object Original | Where-Object Count -gt 1
"Third-party driver packages: $(@($entries).Count)   with older duplicate versions: $(@($dupes).Count)"

Section "Windows Update driver search (a minute or two)"
$session = New-Object -ComObject Microsoft.Update.Session
$searcher = $session.CreateUpdateSearcher()
$found = $searcher.Search("IsInstalled=0 and Type='Driver' and IsHidden=0").Updates
if ($found.Count -eq 0) { "No driver updates available from Windows Update." }
else { for ($i=0; $i -lt $found.Count; $i++) { "  [$i] $($found.Item($i).Title)" } }
Read-Host "`nPress Enter to go to fixes (Ctrl+C to stop)"

Section "PHASE 2 - FIX: rescan hardware"
pnputil /scan-devices | Out-Host

if ($found.Count -gt 0 -and (Read-Host "Install the $($found.Count) driver update(s) listed above? [y/N]") -eq 'y') {
  Section "Downloading + installing driver updates"
  $coll = New-Object -ComObject Microsoft.Update.UpdateColl
  foreach ($u in $found) { if (-not $u.EulaAccepted) { $u.AcceptEula() }; [void]$coll.Add($u) }
  $dl = $session.CreateUpdateDownloader(); $dl.Updates = $coll; [void]$dl.Download()
  $inst = $session.CreateUpdateInstaller(); $inst.Updates = $coll; $r = $inst.Install()
  "Install result code: $($r.ResultCode) (2 = succeeded)   Reboot needed: $($r.RebootRequired)" }

if ($dupes -and (Read-Host "Remove older unused duplicate driver packages? [y/N]") -eq 'y') {
  Section "Removing old duplicate driver packages"
  foreach ($g in $dupes) {
    $sorted = $g.Group | Sort-Object { try { [version]$_.Version } catch { [version]'0.0' } } -Descending
    foreach ($old in ($sorted | Select -Skip 1)) {
      $out = pnputil /delete-driver $old.Inf 2>&1 | Out-String   # no /force: Windows refuses if it's in use
      if ($LASTEXITCODE -eq 0) { "removed $($old.Inf) ($($old.Original) v$($old.Version))" } else { "kept $($old.Inf) - in use" } } } }

Section "DONE"
"Graphics, Wi-Fi and chipset drivers are best from the PC maker's support page (Dell/HP/Lenovo app) - Windows Update can lag."
"If anything misbehaves: Start > 'Create a restore point' > System Restore > pick 'Before driver optimizer'."
"Restart the PC now."
Stop-Transcript | Out-Null
