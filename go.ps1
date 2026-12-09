# Short launcher: irm https://raw.githubusercontent.com/kwuabara/pc-toolkit/main/go.ps1 | iex
$z="$env:TEMP\pct.zip"
iwr https://github.com/kwuabara/pc-toolkit/archive/refs/heads/main.zip -OutFile $z -UseBasicParsing
Expand-Archive $z C:\pc-toolkit -Force
$d="C:\pc-toolkit\pc-toolkit-main"
Get-ChildItem $d | Unblock-File
Write-Host "`nTools saved to $d" -ForegroundColor Green
Write-Host " 1 = PC cleanup   2 = Printer fix   3 = Driver optimizer"
$c = Read-Host "Pick 1, 2 or 3"
$f = @{ '1'='Clean-PC.ps1'; '2'='Fix-Printer.ps1'; '3'='Optimize-Drivers.ps1' }[$c]
if ($f) { Start-Process powershell -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -NoExit -File `"$d\$f`"" }
