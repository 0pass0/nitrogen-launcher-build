# Prints the link flags configure generated for the Nitrogen program. Used to
# explain a console or GUI subsystem without paying for a full Gecko build.
$ErrorActionPreference = "Stop"
$objdir = "gecko/obj-nitrogen-spike"

$backend = Join-Path $objdir "nitrogen-spike/backend.mk"
if (Test-Path $backend) {
  Write-Output "--- $backend ---"
  Get-Content $backend
} else {
  Write-Output "$backend missing"
}

$makefile = Join-Path $objdir "nitrogen-spike/Makefile"
if (Test-Path $makefile) {
  Write-Output "--- $makefile (link flags) ---"
  Select-String -Path $makefile -Pattern "SUBSYSTEM|LDFLAGS" |
    ForEach-Object { $_.Line }
} else {
  Write-Output "$makefile missing"
}
