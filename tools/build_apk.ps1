[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot

function Invoke-RequiredCommand {
    param(
        [Parameter(Mandatory)]
        [string]$Name,
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required command not found: $Name"
    }

    & $Name @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Name failed with exit code $LASTEXITCODE."
    }
}

Push-Location $repoRoot
try {
    Write-Host 'Preparing the optional private SDK...'
    Invoke-RequiredCommand -Name 'dart' -Arguments @('tools/prepare_ikun.dart')

    Write-Host 'Resolving Flutter dependencies...'
    Invoke-RequiredCommand -Name 'flutter' -Arguments @('pub', 'get')

    Write-Host 'Building the arm64 Release APK...'
    Invoke-RequiredCommand -Name 'flutter' -Arguments @(
        'build',
        'apk',
        '--release',
        '--target-platform=android-arm64',
        '--obfuscate',
        '--split-debug-info=build/symbols/arm64'
    )

    $apkPath = Join-Path $repoRoot 'build/app/outputs/flutter-apk/app-release.apk'
    if (-not (Test-Path -LiteralPath $apkPath)) {
        throw "The APK was not produced: $apkPath"
    }

    $apk = Get-Item -LiteralPath $apkPath
    Write-Host ("APK ready: {0} ({1:N2} MB)" -f $apk.FullName, ($apk.Length / 1MB))
    Write-Host 'Dart symbols: build/symbols/arm64'
}
finally {
    Pop-Location
}
