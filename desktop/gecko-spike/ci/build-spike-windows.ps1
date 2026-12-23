# Builds the Nitrogen engine spike (Windows) inside a pinned Gecko checkout.
# Run from the repository root in a MozillaBuild shell or a Buildkite Windows agent.
# -ConfigureOnly runs only the setup and Gecko's configure step (a cheap check).
param(
  [switch]$ConfigureOnly,
  # Builds nitrogen.exe and nothing else. Used by the public build harness, which
  # carries no UI files: the launcher is dropped into a runtime packaged elsewhere.
  [switch]$LauncherOnly,
  # Ships the bundled UI WebExtension. Off by default: it requests the tabs and
  # contextualIdentities APIs, which only the Firefox browser layer implements, so
  # in this toolkit build its startup throws and leaves a promise pending that
  # AsyncShutdown then times out on at shutdown - aborting the process. Turn this
  # back on once desktop/extension stops using browser-only APIs.
  [switch]$IncludeBundledExtension
)
$ErrorActionPreference = "Stop"

function Assert-NativeExitCode([string]$Step) {
  if ($LASTEXITCODE -ne 0) {
    throw "$Step failed with exit code $LASTEXITCODE"
  }
}

# MozillaBuild provides the Windows shell tools mach expects at C:\mozilla-build.
if (-not (Test-Path "C:\mozilla-build\start-shell.bat")) {
  $installer = Join-Path $env:TEMP "MozillaBuildSetup.exe"
  Invoke-WebRequest -UseBasicParsing -Uri "https://ftp.mozilla.org/pub/mozilla/libraries/win32/MozillaBuildSetup-Latest.exe" -OutFile $installer
  Start-Process -FilePath $installer -ArgumentList "/S", "/D=C:\mozilla-build" -Wait
  if (-not (Test-Path "C:\mozilla-build\start-shell.bat")) { throw "MozillaBuild install failed" }
}
$env:MOZILLABUILD = "C:\mozilla-build"

# NASM is needed by Gecko's codec builds (AV1, JPEG, VPX).
if (-not (Get-Command nasm -ErrorAction SilentlyContinue)) {
  # Pinned: NASM 3.x crashed while assembling libvpx's MMX code.
  choco install nasm --version 2.16.01 -y --no-progress
  Assert-NativeExitCode "NASM installation"
  $env:PATH = "C:\Program Files\NASM;$env:PATH"
  if (-not (Get-Command nasm -ErrorAction SilentlyContinue)) { throw "NASM install failed" }
}

# mozilla-central at this commit. Same revision as the Linux build.
$GeckoRevision = "5836a062726f715fda621338a17b51aff30d0a8c"
$Repo = "https://github.com/mozilla/gecko-dev"
$Gecko = Join-Path $PWD "gecko"

if (-not (Test-Path (Join-Path $Gecko ".git"))) {
  git init -q $Gecko
  Assert-NativeExitCode "Gecko repository initialization"
  git -C $Gecko remote add origin $Repo
  Assert-NativeExitCode "Gecko remote configuration"
  git -C $Gecko fetch -q --depth 1 origin $GeckoRevision
  Assert-NativeExitCode "Pinned Gecko fetch"
  git -C $Gecko checkout -q FETCH_HEAD
  Assert-NativeExitCode "Pinned Gecko checkout"
}
$actual = git -C $Gecko rev-parse HEAD
if ($actual -ne $GeckoRevision) { throw "Gecko revision $actual does not match pinned $GeckoRevision" }

# Place the spike in the tree and register it with the build.
Copy-Item -Recurse -Force "desktop/gecko-spike" (Join-Path $Gecko "nitrogen-spike")
Remove-Item -Recurse -Force (Join-Path $Gecko "nitrogen-spike/ci")
$mozbuild = Join-Path $Gecko "moz.build"
if (-not (Select-String -Path $mozbuild -Pattern 'DIRS \+= \["nitrogen-spike"\]' -Quiet)) {
  Add-Content -Path $mozbuild -Value 'DIRS += ["nitrogen-spike"]'
}

# Let the Remote Settings generator accept the spike app (no dumps for us).
$gen = Join-Path $Gecko "services/settings/dumps/gen_last_modified.py"
(Get-Content -Raw $gen).Replace('        "comm/suite",' + "`n" + '    ), (', '        "comm/suite",' + "`n" + '        "nitrogen-spike",' + "`n" + '    ), (') | Set-Content -NoNewline $gen

Copy-Item -Force "desktop/gecko-spike/ci/mozconfig.windows" (Join-Path $Gecko "mozconfig")

# xul.dll calls PropVariant*/Variant* functions that live in propsys.dll, so link propsys.lib
# next to oleaut32 for the Windows build of libxul.
$libxulMoz = Join-Path $Gecko "toolkit/library/moz.build"
$libxulText = Get-Content -Raw $libxulMoz
if ($libxulText -notmatch '"oleaut32",\r?\n') { throw "oleaut32 link entry not found in toolkit/library/moz.build" }
if ($libxulText -notmatch '"propsys"') {
  # Only add it once, so a reused Gecko checkout does not get a second copy.
  $libxulText = $libxulText -replace '("oleaut32",)(\r?\n)', '$1$2        "propsys",$2'
}
Set-Content -NoNewline -Path $libxulMoz -Value $libxulText

# Use Rust 1.82.0, the minimum this Gecko revision declares (MINIMUM_RUST_VERSION).
# Newer Rust (1.99.1 on the agent) failed to link xul.dll with missing Windows functions.
rustup toolchain install 1.82.0 --profile minimal
Assert-NativeExitCode "Rust 1.82.0 installation"
rustup default 1.82.0
Assert-NativeExitCode "Rust toolchain selection"
rustc --version
Assert-NativeExitCode "Rust version check"

# Gecko's configure needs the source of the pinned `windows` Rust crate.
# Fetch that exact version from crates.io with cargo.
$wrs = Join-Path $env:TEMP "nitrogen-windows-rs"
New-Item -ItemType Directory -Force -Path $wrs | Out-Null
Set-Content -Path (Join-Path $wrs "Cargo.toml") -Value "[package]`nname = `"wrs`"`nversion = `"0.1.0`"`nedition = `"2021`"`n`n[dependencies]`nwindows = `"=0.58.0`"`n"
Set-Content -Path (Join-Path $wrs "src/lib.rs") -Value "" -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path (Join-Path $wrs "src") | Out-Null
Set-Content -Path (Join-Path $wrs "src/lib.rs") -Value ""
cargo fetch --manifest-path (Join-Path $wrs "Cargo.toml")
Assert-NativeExitCode "Windows Rust crate fetch"
$wrsDir = Get-ChildItem -Directory -Path "$env:USERPROFILE\.cargo\registry\src\*\windows-0.58.0" | Select-Object -First 1
if (-not $wrsDir) { throw "windows-0.58.0 crate source not found after cargo fetch" }
$env:MOZ_WINDOWS_RS_DIR = $wrsDir.FullName

# Gecko needs cbindgen 0.27.0; newer versions generate a broken webrender header.
cargo install cbindgen --version 0.27.0 --locked --force
Assert-NativeExitCode "cbindgen installation"

Push-Location $Gecko
try {
  if ($ConfigureOnly) {
    python mach configure
    Assert-NativeExitCode "Gecko configure"
    Write-Output "Configure check passed"
    exit 0
  }
  # Capped at 4 jobs: an assembler crashed under full parallelism in the last run.
  python mach build -j4
  Assert-NativeExitCode "Gecko build"
  if (-not $LauncherOnly) {
    # Packaging creates omni.ja, which holds the browser's built-in code and resources.
    # Without it the browser crashes at startup.
    python mach package
    Assert-NativeExitCode "Gecko packaging"
  }
} finally {
  Pop-Location
}
# Take the exe the packager produced, not the first nitrogen.exe the recursive
# search happens to find.
$exe = Get-Item (Join-Path $Gecko "obj-nitrogen-spike/dist/bin/nitrogen.exe") -ErrorAction SilentlyContinue
if (-not $exe) { throw "nitrogen.exe was not produced at dist/bin" }

# A console-subsystem exe opens a black terminal window beside the browser. The
# subsystem lives at offset 68 of the PE optional header: 2 is Windows, 3 is console.
function Get-PeSubsystem([string]$Path) {
  $stream = [System.IO.File]::OpenRead($Path)
  try {
    $reader = New-Object System.IO.BinaryReader($stream)
    $stream.Position = 0x3C
    $lfanew = $reader.ReadInt32()
    $stream.Position = $lfanew
    if ($reader.ReadUInt32() -ne 0x00004550) { throw "$Path is not a PE file" }
    $stream.Position = $lfanew + 4 + 20 + 68
    return $reader.ReadUInt16()
  } finally {
    $stream.Dispose()
  }
}
$subsystem = Get-PeSubsystem $exe.FullName
if ($subsystem -ne 2) {
  throw "nitrogen.exe uses PE subsystem $subsystem (3 means console). Check the -SUBSYSTEM flag in nitrogen-spike/moz.build."
}
Write-Output "nitrogen.exe subsystem: 2 (Windows GUI, no console window)"

if ($LauncherOnly) {
  New-Item -ItemType Directory -Force -Path artifacts | Out-Null
  Copy-Item -Force $exe.FullName artifacts/
  Write-Output "Launcher-only build: $((Resolve-Path 'artifacts/nitrogen.exe').Path)"
  exit 0
}
# mach package writes omni.ja into a folder named after the app (dist/nitrogen/bin),
# not dist/bin. Find it and copy it next to xul.dll, where the runtime expects it.
$omni = Get-ChildItem -Recurse -Filter "omni.ja" (Join-Path $Gecko "obj-nitrogen-spike/dist") | Select-Object -First 1
if (-not $omni) { throw "omni.ja was not produced by mach package" }
Write-Output "Found omni.ja at $($omni.FullName)"
Copy-Item -Force $omni.FullName (Join-Path $Gecko "obj-nitrogen-spike/dist/bin/omni.ja")

# The build does not stage the engine DLL into dist/bin, so copy it there.
$xul = Get-ChildItem -Recurse -Filter "xul.dll" (Join-Path $Gecko "obj-nitrogen-spike") | Select-Object -First 1
if (-not $xul) { throw "xul.dll was not produced" }
$binDir = Join-Path $Gecko "obj-nitrogen-spike/dist/bin"
if ((Split-Path $xul.FullName -Parent) -ne (Resolve-Path $binDir).Path) {
  Copy-Item -Force $xul.FullName $binDir
}
if (-not (Test-Path (Join-Path $binDir "xul.dll"))) { throw "xul.dll missing from dist/bin" }

# Copy the browser UI and startup hook into the runtime folder as plain files, so they
# can be edited and tested on a PC without rebuilding Gecko.
$uiDir = Join-Path $binDir "nitrogen-ui"
New-Item -ItemType Directory -Force -Path $uiDir | Out-Null
Copy-Item -Recurse -Force "desktop/gecko-spike/chrome/content" $uiDir
Copy-Item -Force "desktop/gecko-spike/chrome/chrome.manifest" $uiDir
# The experimental standalone window ships beside the classic shell so it can be
# opened with -nitrogen-shell standalone without rebuilding Gecko. It resolves as
# chrome://nitrogen/content/frontend/ through the chrome.manifest copied above.
Copy-Item -Recurse -Force "desktop/engine/frontend" (Join-Path $uiDir "content")
New-Item -ItemType Directory -Force -Path (Join-Path $binDir "components") | Out-Null
Copy-Item -Force "desktop/gecko-spike/components/NitrogenStartup.sys.mjs" (Join-Path $binDir "components")
Copy-Item -Force "desktop/gecko-spike/components/components.manifest" (Join-Path $binDir "components")
Add-Content -Path (Join-Path $binDir "chrome.manifest") -Value "manifest nitrogen-ui/chrome.manifest"
# Gecko reads component registrations only through chrome.manifest, so list ours there.
# Without this line the startup hook never runs and no browser window opens.
Add-Content -Path (Join-Path $binDir "chrome.manifest") -Value "manifest components/components.manifest"
# Default preferences for Nitrogen (no telemetry, privacy defaults).
New-Item -ItemType Directory -Force -Path (Join-Path $binDir "defaults/pref") | Out-Null
Copy-Item -Force "desktop/gecko-spike/defaults/pref/nitrogen.js" (Join-Path $binDir "defaults/pref")

# The ZIP specification puts forward slashes in entry names. Compress-Archive
# writes backslashes, and so does ZipFile::CreateFromDirectory under .NET
# Framework, which is what Windows PowerShell runs on: both were seen producing
# names like "actors\Foo.sys.mjs". Entries are therefore added one at a time so
# the separator is chosen here.
Add-Type -AssemblyName System.IO.Compression.FileSystem
function New-ZipFromDirectory([string]$Source, [string]$Destination) {
  if (Test-Path $Destination) { Remove-Item -Force $Destination }
  $root = (Resolve-Path $Source).Path.TrimEnd("\")
  $archive = [System.IO.Compression.ZipFile]::Open(
    $Destination, [System.IO.Compression.ZipArchiveMode]::Create)
  try {
    Get-ChildItem -LiteralPath $root -Recurse -File -Force | ForEach-Object {
      $entryName = $_.FullName.Substring($root.Length + 1).Replace("\", "/")
      [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $archive, $_.FullName, $entryName,
        [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
  } finally {
    $archive.Dispose()
  }
  if (-not (Test-Path $Destination)) { throw "failed to write $Destination" }
}

# Stage the bundled Nitrogen UI WebExtension as an app-distributed add-on. Gecko's
# XPI provider scans distribution/extensions on startup; without this the start page,
# editor, file manager and settings pages referenced by the shell do not exist.
if ($IncludeBundledExtension) {
  $extDir = Join-Path $binDir "distribution/extensions"
  New-Item -ItemType Directory -Force -Path $extDir | Out-Null
  # An XPI is a ZIP with a different extension, and ZipFile does not care about the
  # name, so no rename is needed.
  $xpi = Join-Path $extDir "newtab@nitrogen.browser.xpi"
  New-ZipFromDirectory "desktop/extension" $xpi
  if (-not (Test-Path $xpi)) { throw "Bundled extension XPI was not produced" }
  Write-Output "Staged bundled extension at $xpi"
} else {
  Write-Output "Bundled extension not staged (-IncludeBundledExtension not set)"
}

# Licence files must travel with the binary: MPL-2.0 needs its text and the
# source offer, and the PolyForm terms must reach every recipient.
Copy-Item -Force "LICENSE" (Join-Path $binDir "LICENSE.txt")
Copy-Item -Force "LICENSES.md" (Join-Path $binDir "LICENSES.md")
Copy-Item -Force "NOTICE" (Join-Path $binDir "NOTICE.txt")
New-Item -ItemType Directory -Force -Path (Join-Path $binDir "licenses") | Out-Null
Copy-Item -Force "licenses/MPL-2.0.txt" (Join-Path $binDir "licenses/MPL-2.0.txt")
Write-Output "Staged licence files at $binDir"

# The installer uses the same Nitrogen icon for its own window and for the uninstaller entry.
Copy-Item -Force "desktop/gecko-spike/branding/nitrogen.ico" $binDir


# The exe imports vcruntime140.dll and msvcp140.dll. Gecko's dist/bin does not carry
# them, so a machine without the Visual C++ redistributable cannot start the browser.
foreach ($runtimeDll in @("vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll")) {
  $source = Join-Path $env:SystemRoot "System32/$runtimeDll"
  if (Test-Path $source) {
    Copy-Item -Force $source $binDir
    Write-Output "Bundled $runtimeDll"
  } else {
    Write-Warning "$runtimeDll is not on the build machine; the runtime will need the Visual C++ redistributable"
  }
}
# Give the exe the Nitrogen icon instead of Gecko's default. rcedit is pinned and its
# package checksum is verified. This step is optional: on failure the exe keeps the
# default icon and the build still succeeds.
try {
  $rceditTgz = Join-Path $env:TEMP "rcedit-5.0.2.tgz"
  Invoke-WebRequest -UseBasicParsing -Uri "https://registry.npmjs.org/rcedit/-/rcedit-5.0.2.tgz" -OutFile $rceditTgz
  $sha = [Convert]::ToBase64String([System.Security.Cryptography.SHA512]::Create().ComputeHash([System.IO.File]::ReadAllBytes($rceditTgz)))
  if ($sha -ne "dgysxaeXZ4snLpPjn8aVtHvZDCx+aRcvZbaWBgl1poU6OPustMvOkj9a9ZqASQ6i5Y5szJ13LSvglEOwrmgUxA==") {
    throw "rcedit checksum does not match the pinned package"
  }
  $rceditDir = Join-Path $env:TEMP "rcedit-5.0.2"
  New-Item -ItemType Directory -Force -Path $rceditDir | Out-Null
  tar -xzf $rceditTgz -C $rceditDir
  if ($LASTEXITCODE -ne 0) { throw "could not unpack rcedit" }
  $iconPath = (Resolve-Path "desktop/gecko-spike/branding/nitrogen.ico").Path
  & (Join-Path $rceditDir "package/bin/rcedit-x64.exe") $exe.FullName --set-icon $iconPath
  if ($LASTEXITCODE -ne 0) { throw "rcedit failed with exit code $LASTEXITCODE" }
  Write-Output "Applied the Nitrogen icon to $($exe.Name)"
} catch {
  Write-Warning "Icon not applied: $($_.Exception.Message). The exe keeps Gecko's default icon."
}

New-Item -ItemType Directory -Force -Path artifacts | Out-Null
Copy-Item $exe.FullName artifacts/

# Keep Gecko's runtime folder too, so the UI can be built and run later without rebuilding Gecko.
$runtime = Join-Path $Gecko "obj-nitrogen-spike/dist/bin"
New-ZipFromDirectory $runtime (Join-Path (Resolve-Path "artifacts").Path "nitrogen-runtime-windows.zip")

# Build the setup executable. Setup downloads the runtime ZIP from GitHub and checks its digest,
# so the digest is passed in at compile time.
# The installer is optional for this build. If it fails, the exe and runtime ZIP above
# are still kept as artifacts, so a packaging problem cannot discard a finished build.
try {
  if (-not (Get-Command ISCC.exe -ErrorAction SilentlyContinue)) {
    choco install innosetup --version 6.4.3 -y --no-progress
    if ($LASTEXITCODE -ne 0) { throw "Inno Setup installation failed with exit code $LASTEXITCODE" }
    $env:PATH = "${env:ProgramFiles(x86)}\Inno Setup 6;$env:PATH"
  }
  $iscc = (Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source
  if (-not $iscc) { throw "Inno Setup compiler (ISCC.exe) is unavailable" }
  $runtimeHash = (Get-FileHash -Algorithm SHA256 -LiteralPath "artifacts/nitrogen-runtime-windows.zip").Hash.ToLowerInvariant()
  $artifactDir = (Resolve-Path "artifacts").Path
  & $iscc /DAppVersion=1.0.0 /DRuntimeSha256=$runtimeHash "/O$artifactDir" "desktop/scripts/nitrogen-installer.iss"
  if ($LASTEXITCODE -ne 0) { throw "Nitrogen installer compilation failed with exit code $LASTEXITCODE" }
  if (-not (Test-Path (Join-Path $artifactDir "Nitrogen-Setup-x64.exe"))) {
    throw "Inno Setup did not produce Nitrogen-Setup-x64.exe"
  }
  Write-Output "Built $($exe.Name) and Nitrogen-Setup-x64.exe"
} catch {
  Write-Warning "Installer not built: $($_.Exception.Message). The exe and runtime ZIP are still in artifacts/."
  Write-Output "Built $($exe.Name) (installer skipped)"
}
