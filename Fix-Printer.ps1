<#
  Fix-Printer.ps1 - check, then fix common Windows printer problems.
  Run as Administrator (or double-click Run-PrinterFix.bat).
  Phase 1 CHECK : spooler service, printers, status, ports, drivers, stuck jobs, network printer reachability.
  Phase 2 FIX   : restart spooler, clear stuck jobs, repair spooler settings, remove offline duplicate
                  copies (asks Y/N each), set default printer, print a test page.
  Log saved to the Desktop.
#>
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Host "Run PowerShell as Administrator." -ForegroundColor Red; exit 1 }
$desk=[Environment]::GetFolderPath('Desktop'); $stamp="{0:yyyy-MM-dd_HHmm}" -f (Get-Date)
Start-Transcript -Path (Join-Path $desk "Printer-Fix-$stamp.txt") | Out-Null
function Section($t){ Write-Host "`n==================== $t ====================" -ForegroundColor Cyan }
$problems=@()

Section "PHASE 1 - CHECK: Print Spooler"
$sp = Get-Service Spooler
"Spooler: $($sp.Status)  (startup: $($sp.StartType))"
if ($sp.Status -ne 'Running') { $problems += "Print Spooler is not running." }
if ($sp.StartType -ne 'Automatic') { $problems += "Print Spooler isn't set to start automatically." }

Section "Printers"
$printers = Get-Printer -ErrorAction SilentlyContinue
$printers | Select Name, PrinterStatus, DriverName, PortName, Shared, Type | Format-Table -AutoSize -Wrap
$def = Get-CimInstance Win32_Printer | Where-Object Default
"Default printer: $($def.Name)"
foreach ($p in $printers) {
  if ($p.PrinterStatus -notin 'Normal','Idle',0,3) { $problems += "'$($p.Name)' status: $($p.PrinterStatus)" }
  if ($p.Name -match 'Copy \d|\(\d\)') { $problems += "'$($p.Name)' looks like a duplicate copy." } }

Section "Stuck print jobs"
$jobs = foreach ($p in $printers) { Get-PrintJob -PrinterName $p.Name -ErrorAction SilentlyContinue }
if ($jobs) { $jobs | Select PrinterName, DocumentName, JobStatus, SubmittedTime | Format-Table -AutoSize; $problems += "$(@($jobs).Count) job(s) sitting in the queue." }
else { "Queue is empty." }

Section "Network printer reachability"
foreach ($p in $printers) {
  $port = Get-PrinterPort -Name $p.PortName -ErrorAction SilentlyContinue
  $ip = $port.PrinterHostAddress
  if (-not $ip -and $p.PortName -match '(\d{1,3}\.){3}\d{1,3}') { $ip = $Matches[0] }
  if ($ip) {
    $ok = Test-Connection $ip -Count 2 -Quiet
    "{0,-40} {1,-16} {2}" -f $p.Name, $ip, ($(if($ok){'reachable'}else{'NOT reachable'}))
    if (-not $ok) { $problems += "'$($p.Name)' at $ip isn't answering - check it's on, on Wi-Fi, and its IP didn't change (give it a reserved IP in the router)." }
    if ($port.SNMPEnabled) { "   SNMP status checking is ON for this port (can make Windows falsely show Offline)." } } }

Section "Printer drivers"
Get-PrinterDriver | Select Name, Manufacturer, MajorVersion, @{n='Date';e={$_.DriverDate}} | Format-Table -AutoSize -Wrap
Get-PrinterDriver | Where-Object { $_.DriverDate -and $_.DriverDate -lt (Get-Date).AddYears(-5) } | ForEach-Object { $problems += "Driver '$($_.Name)' is over 5 years old - get the latest from the maker's site." }

Section "PHASE 1 SUMMARY"
if ($problems) { $problems | ForEach-Object { Write-Host " ! $_" -ForegroundColor Yellow } } else { "No obvious problems found." }
Read-Host "`nPress Enter to run the fixes (Ctrl+C to stop)"

Section "PHASE 2 - FIX: restart spooler + clear stuck jobs"
Stop-Service Spooler -Force
Remove-Item "$env:WINDIR\System32\spool\PRINTERS\*" -Force -ErrorAction SilentlyContinue
Set-Service Spooler -StartupType Automatic
sc.exe failure Spooler reset= 86400 actions= restart/5000/restart/5000/restart/5000 | Out-Null
Start-Service Spooler
"Spooler restarted, queue cleared, set to auto-start and auto-restart if it crashes."

Section "Turn off SNMP false-offline on network ports"
Get-PrinterPort | Where-Object { $_.PrinterHostAddress -and $_.SNMPEnabled } | ForEach-Object {
  try { Set-PrinterPort -Name $_.Name -SNMPEnabled $false -ErrorAction Stop; "SNMP off on $($_.Name)" } catch { "Couldn't change $($_.Name)" } }

Section "Duplicate / dead printers (you decide)"
foreach ($p in (Get-Printer)) {
  if ($p.Name -match 'Copy \d|\(\d\)' -or $p.PrinterStatus -eq 'Offline') {
    $a = Read-Host "Remove printer '$($p.Name)' ($($p.PrinterStatus))? [y/N]"
    if ($a -eq 'y') { Remove-Printer -Name $p.Name -ErrorAction SilentlyContinue; "  removed" } } }

Section "Default printer"
reg add "HKCU\Software\Microsoft\Windows NT\CurrentVersion\Windows" /v LegacyDefaultPrinterMode /t REG_DWORD /d 1 /f | Out-Null
"Stopped Windows from switching the default printer on its own."
$list = @(Get-Printer | Where-Object { $_.Name -notmatch 'PDF|XPS|OneNote|Fax' })
for ($i=0; $i -lt $list.Count; $i++) { "  [$i] $($list[$i].Name)" }
$pick = Read-Host "Number of the printer to make default (Enter to skip)"
if ($pick -match '^\d+$' -and [int]$pick -lt $list.Count) {
  (Get-CimInstance Win32_Printer -Filter "Name='$($list[[int]$pick].Name -replace "'","''")'") | Invoke-CimMethod -MethodName SetDefaultPrinter | Out-Null
  "Default set to $($list[[int]$pick].Name)"
  if ((Read-Host "Print a test page to it? [y/N]") -eq 'y') {
    (Get-CimInstance Win32_Printer -Filter "Name='$($list[[int]$pick].Name -replace "'","''")'") | Invoke-CimMethod -MethodName PrintTestPage | Out-Null; "Test page sent." } }

Section "DONE"
"If it still fails: unplug the printer 30 s, then remove it in Settings > Bluetooth & devices > Printers and re-add it with the newest driver from the maker's website."
Stop-Transcript | Out-Null
