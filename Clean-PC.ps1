<#
  Clean-PC.ps1  -  Check first, then clean up what slows Windows down.
  HOW TO RUN (as Administrator):
    1. Right-click Start > Terminal (Admin)  or  Windows PowerShell (Admin)
    2. cd to the folder with this file, then:
         Set-ExecutionPolicy -Scope Process Bypass -Force
         .\Clean-PC.ps1
  Phase 1 CHECK : system info, disk health, free space, Windows file integrity
                  (DISM ScanHealth + SFC verify), Defender quick scan, heavy processes, startup apps.
  Phase 2 CLEAN : temp/cache/crash dumps, Windows Update cache, old component files,
                  asks Y/N before disabling each startup app (backed up), drive optimize.
  Phase 3 REPAIR: only runs if Phase 1 found corrupted Windows files.
  Never touches Documents, Desktop, Downloads, Pictures, browser passwords/bookmarks or the Recycle Bin.
  Full log + startup backup saved to the Desktop.
#>

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Run PowerShell as Administrator, then run this again." -ForegroundColor Red; exit 1 }

$desk  = [Environment]::GetFolderPath('Desktop')
$stamp = "{0:yyyy-MM-dd_HHmm}" -f (Get-Date)
$log   = Join-Path $desk "PC-Cleanup-$stamp.txt"
Start-Transcript -Path $log | Out-Null
function Section($t){ Write-Host "`n==================== $t ====================" -ForegroundColor Cyan }
function FreeGB { [math]::Round((Get-PSDrive C).Free/1GB,2) }
$problems = @()

# ===================== PHASE 1: CHECK =====================
Section "PHASE 1 - CHECK"
$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
$cpu = Get-CimInstance Win32_Processor | Select -First 1
"{0} build {1}" -f $os.Caption, $os.BuildNumber
"CPU: $($cpu.Name)"
$ramGB = [math]::Round($cs.TotalPhysicalMemory/1GB,1)
$upDays = ((Get-Date)-$os.LastBootUpTime).TotalDays
"RAM: $ramGB GB    Uptime: {0:N1} days" -f $upDays
if ($ramGB -lt 8)  { $problems += "Only $ramGB GB RAM - 8-16 GB recommended." }
if ($upDays -gt 7) { $problems += "Not restarted in {0:N0} days." -f $upDays }

Section "Disk health"
Get-PhysicalDisk | Select FriendlyName, MediaType, HealthStatus, OperationalStatus, @{n='SizeGB';e={[math]::Round($_.Size/1GB)}} | Format-Table -AutoSize
Get-PhysicalDisk | Where-Object { $_.HealthStatus -ne 'Healthy' } | ForEach-Object { $problems += "Disk '$($_.FriendlyName)' health: $($_.HealthStatus) - back up data, drive may be failing." }
if (Get-PhysicalDisk | Where-Object MediaType -eq 'HDD') { $problems += "Has a spinning hard drive (HDD) - an SSD upgrade is the single biggest speed boost." }
$before = FreeGB; $sizeGB = [math]::Round((Get-PSDrive C).Used/1GB + $before)
"C: free: $before GB of $sizeGB GB"
if ($before -lt 15) { $problems += "Low disk space on C: ($before GB free)." }

Section "Windows file integrity (checksum check) - DISM ScanHealth"
$dism = (Dism.exe /Online /Cleanup-Image /ScanHealth) -join "`n"; $dism | Out-Host
$needRepair = $dism -match 'repairable|corrupt'
Section "Windows file integrity - SFC verify only"
$sfc = (sfc /verifyonly) -join "`n" -replace "`0",""; $sfc | Out-Host
if ($sfc -match 'found integrity violations') { $needRepair = $true }
if ($needRepair) { $problems += "Windows system files are corrupted - Phase 3 will repair them." } else { "System files OK." }

Section "Malware - Windows Defender quick scan"
try {
    Update-MpSignature -ErrorAction SilentlyContinue
    Start-MpScan -ScanType QuickScan -ErrorAction Stop
    $threats = Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddHours(-1) }
    if ($threats) { $problems += "Defender found $(@($threats).Count) threat(s) - check Windows Security > Protection history."; $threats | Format-Table -AutoSize }
    else { "No threats found." }
} catch { "Defender scan not available (another antivirus may be installed): $($_.Exception.Message)" }

Section "Heaviest processes right now"
Get-Process | Sort WorkingSet64 -Desc | Select -First 12 Name, @{n='MemMB';e={[math]::Round($_.WorkingSet64/1MB)}}, @{n='CPUsec';e={[math]::Round($_.CPU)}} | Format-Table -AutoSize

Section "Startup apps"
$runKeys = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
$startup = foreach ($k in $runKeys) { if (Test-Path $k) { $p = Get-ItemProperty $k
    $p.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { [pscustomobject]@{Key=$k; Name=$_.Name; Command=$_.Value} } } }
$startup | Format-Table Name, Command -AutoSize -Wrap
"Startup app count: $(@($startup).Count)"
if (@($startup).Count -gt 8) { $problems += "$(@($startup).Count) apps launch at startup." }

Section "PHASE 1 SUMMARY"
if ($problems) { $problems | ForEach-Object { Write-Host " ! $_" -ForegroundColor Yellow } } else { "No major problems found." }
Read-Host "`nPress Enter to start the cleanup (Ctrl+C to stop here)"

# ===================== PHASE 2: CLEAN =====================
Section "PHASE 2 - CLEAN: temp files, caches, crash dumps"
$paths = @("$env:TEMP\*", "$env:WINDIR\Temp\*", "$env:WINDIR\Prefetch\*", "$env:LOCALAPPDATA\Microsoft\Windows\INetCache\*",
  "$env:LOCALAPPDATA\CrashDumps\*", "$env:WINDIR\Minidump\*", "$env:WINDIR\MEMORY.DMP", "$env:WINDIR\LiveKernelReports\*.dmp",
  "$env:ProgramData\Microsoft\Windows\WER\ReportArchive\*", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue\*",
  "$env:WINDIR\Logs\CBS\*.log", "$env:LOCALAPPDATA\Microsoft\Windows\Explorer\thumbcache_*.db")
foreach ($p in $paths) { Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue }
Get-ChildItem C:\Users -Directory -ErrorAction SilentlyContinue | ForEach-Object {
  $u = $_.FullName
  Remove-Item "$u\AppData\Local\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
  # browser CACHE only (not history, passwords, cookies or bookmarks)
  Remove-Item "$u\AppData\Local\Google\Chrome\User Data\*\Cache\*" -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item "$u\AppData\Local\Google\Chrome\User Data\*\Code Cache\*" -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item "$u\AppData\Local\Microsoft\Edge\User Data\*\Cache\*" -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item "$u\AppData\Local\Microsoft\Edge\User Data\*\Code Cache\*" -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item "$u\AppData\Local\Mozilla\Firefox\Profiles\*\cache2\*" -Recurse -Force -ErrorAction SilentlyContinue }
"Temp, cache and crash files cleared."

Section "Windows Update download cache"
Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
Remove-Item "$env:WINDIR\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
Start-Service bits, wuauserv -ErrorAction SilentlyContinue
"Cleared."

Section "Old Windows component files (few minutes)"
Dism.exe /Online /Cleanup-Image /StartComponentCleanup | Out-Host

Section "Startup apps - you decide (Y = disable, Enter = keep)"
$backup = Join-Path $desk "Startup-Backup-$stamp.reg"
foreach ($k in $runKeys) { if (Test-Path $k) { $n = $k -replace 'HKCU:','HKCU' -replace 'HKLM:','HKLM'
  reg export $n "$backup.$([array]::IndexOf($runKeys,$k)).reg" /y | Out-Null } }
foreach ($s in $startup) {
  if ($s.Name -match 'SecurityHealth|Defender|RtkAudio|Realtek|igfx|Synaptics|ETD|Touchpad') { "Keeping $($s.Name) (system/driver)"; continue }
  $a = Read-Host "Disable '$($s.Name)' at startup? [y/N]"
  if ($a -eq 'y') { Remove-ItemProperty -Path $s.Key -Name $s.Name -ErrorAction SilentlyContinue; "  disabled $($s.Name)" } }
"Startup backup saved to Desktop (Startup-Backup-$stamp*.reg) - double-click one to restore."

Section "Power plan"
powercfg /setactive SCHEME_BALANCED | Out-Null
"Power plan set to Balanced (good speed without killing a laptop battery)."

Section "Optimize drive (TRIM on SSD / defrag on HDD)"
Optimize-Volume -DriveLetter C -Verbose -ErrorAction SilentlyContinue

# ===================== PHASE 3: REPAIR (only if needed) =====================
if ($needRepair) {
  Section "PHASE 3 - REPAIR Windows files (20-40 min, don't close)"
  Dism.exe /Online /Cleanup-Image /RestoreHealth | Out-Host
  sfc /scannow | Out-Host
}

Section "DONE"
$after = FreeGB
"Free space on C: $before GB  ->  $after GB   (freed {0:N2} GB)" -f ($after-$before)
if ($problems) { "Things still worth fixing:"; $problems | ForEach-Object { " - $_" } }
"Log: $log"
Stop-Transcript | Out-Null
Write-Host "`nRestart the PC now to finish." -ForegroundColor Green
