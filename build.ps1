<#
.SYNOPSIS
    Build snapclient on Windows (Visual Studio + vcpkg).

.DESCRIPTION
    Sets up vcpkg and the dependencies if needed, then configures and builds
    the client. The binary is written to "bin\Release\snapclient.exe".
    There is no Windows server, snapserver has to run on Linux, macOS or FreeBSD.

.EXAMPLE
    .\build.ps1
    .\build.ps1 -Ssl -Clean
#>
[CmdletBinding()]
param(
    # Build with SSL support (wss://), installs openssl through vcpkg
    [switch]$Ssl,
    # Delete the build directory before building
    [switch]$Clean,
    # Build with debug symbols and without optimization
    [switch]$DebugBuild,
    # Stop a running snapclient.exe, it would block writing the new binary
    [switch]$Force
)

$ErrorActionPreference = "Stop"
$scriptDir = $PSScriptRoot
$buildDir = Join-Path $scriptDir "build-win"

function Find-Cmake {
    $cmake = Get-Command cmake.exe -ErrorAction SilentlyContinue
    if ($cmake) { return $cmake.Source }
    $bundled = Get-ChildItem "${env:ProgramFiles}\Microsoft Visual Studio\*\*\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe" -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($bundled) { return $bundled.FullName }
    throw "CMake not found. Install it, or install the 'Desktop development with C++' workload of Visual Studio."
}

# A running snapclient holds a lock on the binary and makes the linker fail
$running = Get-Process snapclient -ErrorAction SilentlyContinue
if ($running) {
    if (-not $Force) {
        throw "snapclient.exe is running (pid $($running.Id -join ', ')) and would block the build. Stop it, or pass -Force."
    }
    Write-Host "==> Stopping running snapclient.exe"
    Stop-Process -InputObject $running -Force
    Start-Sleep -Seconds 1
}

# vcpkg: use VCPKG_ROOT, an existing checkout in the home directory, or clone it
$vcpkgRoot = $env:VCPKG_ROOT
if (-not $vcpkgRoot) { $vcpkgRoot = Join-Path $HOME "vcpkg" }
if (-not (Test-Path (Join-Path $vcpkgRoot ".git"))) {
    Write-Host "==> Cloning vcpkg to $vcpkgRoot"
    git clone --depth 1 https://github.com/microsoft/vcpkg $vcpkgRoot
}
$vcpkgExe = Join-Path $vcpkgRoot "vcpkg.exe"
if (-not (Test-Path $vcpkgExe)) {
    Write-Host "==> Bootstrapping vcpkg"
    & (Join-Path $vcpkgRoot "bootstrap-vcpkg.bat") -disableMetrics
}

$packages = @("libflac", "libvorbis", "soxr", "opus", "boost-asio", "boost-beast")
if ($Ssl) { $packages += "openssl" }
Write-Host "==> Installing dependencies: $($packages -join ', ')"
& $vcpkgExe install @packages --triplet x64-windows
if ($LASTEXITCODE -ne 0) { throw "vcpkg install failed" }

if ($Clean -and (Test-Path $buildDir)) {
    Write-Host "==> Removing $buildDir"
    Remove-Item $buildDir -Recurse -Force
}

$cmake = Find-Cmake
$buildType = if ($DebugBuild) { "Debug" } else { "Release" }
$sslOption = if ($Ssl) { "ON" } else { "OFF" }

Write-Host "==> Configuring (ssl: $sslOption)"
& $cmake -S $scriptDir -B $buildDir -G "Visual Studio 17 2022" -A x64 `
    "-DCMAKE_TOOLCHAIN_FILE=$(Join-Path $vcpkgRoot 'scripts\buildsystems\vcpkg.cmake')" `
    "-DBUILD_WITH_SSL=$sslOption"
if ($LASTEXITCODE -ne 0) { throw "CMake configure failed" }

Write-Host "==> Building"
& $cmake --build $buildDir --config $buildType
if ($LASTEXITCODE -ne 0) { throw "Build failed" }

$binary = Join-Path $scriptDir "bin\$buildType\snapclient.exe"
Write-Host ""
Write-Host "==> Done"
Write-Host "    $binary ($(& $binary --version | Select-Object -First 1))"
