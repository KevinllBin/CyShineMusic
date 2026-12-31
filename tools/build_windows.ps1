[CmdletBinding()]
param(
    [string]$OutputDir = 'release-windows',
    [switch]$RequireInstaller,
    [switch]$SkipInstaller,
    [switch]$NoVcRuntime
)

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
    $runningApp = @(Get-Process -Name 'CyShineMusic' -ErrorAction SilentlyContinue)
    if ($runningApp.Count -gt 0) {
        $processIds = ($runningApp | ForEach-Object Id) -join ', '
        throw "CyShineMusic.exe is running (PID $processIds). Close it before building the Windows Release package."
    }

    Write-Host 'Preparing the optional private SDK...'
    Invoke-RequiredCommand -Name 'dart' -Arguments @('tools/prepare_ikun.dart')

    Write-Host 'Resolving Flutter dependencies...'
    Invoke-RequiredCommand -Name 'flutter' -Arguments @('pub', 'get')

    $packageScript = Join-Path $repoRoot 'tools/package_windows.ps1'
    if (-not (Test-Path -LiteralPath $packageScript)) {
        throw "Windows packaging script not found: $packageScript"
    }

    $packageParameters = @{
        OutputDir = $OutputDir
    }
    if ($RequireInstaller) {
        $packageParameters.RequireInstaller = $true
    }
    if ($SkipInstaller) {
        $packageParameters.SkipInstaller = $true
    }
    if ($NoVcRuntime) {
        $packageParameters.NoVcRuntime = $true
    }

    Write-Host 'Building and packaging the Windows Release build...'
    & $packageScript @packageParameters
    if ($LASTEXITCODE -ne 0) {
        throw "Windows packaging failed with exit code $LASTEXITCODE."
    }

    $resolvedOutputDir = [System.IO.Path]::GetFullPath((Join-Path $repoRoot $OutputDir))
    if (-not (Test-Path -LiteralPath $resolvedOutputDir)) {
        throw "Windows output directory was not produced: $resolvedOutputDir"
    }

    Write-Host "Windows packages ready: $resolvedOutputDir"
}
finally {
    Pop-Location
}
