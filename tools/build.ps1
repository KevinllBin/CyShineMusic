[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Target = 'help',
    [string]$OutputDir,
    [switch]$RequireInstaller,
    [switch]$SkipInstaller,
    [switch]$NoVcRuntime
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$targetScript = switch ($Target.Trim().ToLowerInvariant()) {
    'apk' { Join-Path $PSScriptRoot 'build_apk.ps1'; break }
    'win' { Join-Path $PSScriptRoot 'build_windows.ps1'; break }
    'windows' { Join-Path $PSScriptRoot 'build_windows.ps1'; break }
    'window' { Join-Path $PSScriptRoot 'build_windows.ps1'; break }
    default { $null }
}

if (-not $targetScript) {
    Write-Host 'Usage:'
    Write-Host '  build apk'
    Write-Host '  build win'
    Write-Host '  build windows'
    Write-Host '  build window'
    Write-Host ''
    Write-Host 'Windows options:'
    Write-Host '  build win -RequireInstaller'
    Write-Host '  build win -SkipInstaller'
    exit 0
}

$forwarded = @{}
if ($OutputDir) { $forwarded.OutputDir = $OutputDir }
if ($RequireInstaller) { $forwarded.RequireInstaller = $true }
if ($SkipInstaller) { $forwarded.SkipInstaller = $true }
if ($NoVcRuntime) { $forwarded.NoVcRuntime = $true }

& $targetScript @forwarded
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}
