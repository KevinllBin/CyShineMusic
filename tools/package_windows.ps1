[CmdletBinding()]
param(
    [string]$VersionFile = 'windows/version.txt',
    [string]$OutputDir = 'release-windows',
    [switch]$SkipBuild,
    [switch]$SkipInstaller,
    [switch]$RequireInstaller,
    [switch]$NoVcRuntime
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-RepoPath {
    param(
        [Parameter(Mandatory)]
        [string]$RepoRoot,
        [Parameter(Mandatory)]
        [string]$PathValue
    )
    if ([System.IO.Path]::IsPathRooted($PathValue)) {
        return [System.IO.Path]::GetFullPath($PathValue)
    }
    return [System.IO.Path]::GetFullPath((Join-Path $RepoRoot $PathValue))
}

function Find-VcRedistX64Dir {
    $programFilesX86 = ${env:ProgramFiles(x86)}
    if (-not $programFilesX86) {
        return $null
    }
    $vswhere = Join-Path $programFilesX86 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) {
        return $null
    }

    $vsPaths = & $vswhere -products * -latest -property installationPath
    foreach ($vsPath in @($vsPaths)) {
        if (-not $vsPath) { continue }
        $msvcRedistRoot = Join-Path $vsPath 'VC\Redist\MSVC'
        if (-not (Test-Path -LiteralPath $msvcRedistRoot)) { continue }

        $candidate = Get-ChildItem -Path $msvcRedistRoot -Recurse -Filter 'vcruntime140.dll' -ErrorAction SilentlyContinue |
            Where-Object {
                $_.FullName -match '\\x64\\Microsoft\.VC[^\\]*\.CRT\\' -and
                $_.FullName -notmatch '\\onecore\\'
            } |
            Sort-Object FullName -Descending |
            Select-Object -First 1

        if ($candidate) {
            return $candidate.DirectoryName
        }
    }
    return $null
}

function Find-InnoSetupCompiler {
    $cmd = Get-Command iscc -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }

    $candidates = @()
    if (${env:ProgramFiles(x86)}) {
        $candidates += Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'
    }
    if ($env:ProgramFiles) {
        $candidates += Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe'
    }
    if ($env:LOCALAPPDATA) {
        $candidates += Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'
    }

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) {
            return $candidate
        }
    }
    return $null
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$resolvedVersionFile = Resolve-RepoPath -RepoRoot $repoRoot -PathValue $VersionFile
$resolvedOutputDir = Resolve-RepoPath -RepoRoot $repoRoot -PathValue $OutputDir

if (-not (Test-Path -LiteralPath $resolvedVersionFile)) {
    throw "Windows version file not found: $resolvedVersionFile"
}

$rawVersion = (Get-Content -LiteralPath $resolvedVersionFile -Raw).Trim()
if ($rawVersion -notmatch '^(\d+\.\d+\.\d+)\+(\d+)$') {
    throw "Invalid Windows version '$rawVersion' in $resolvedVersionFile. Expected MAJOR.MINOR.PATCH+BUILD (e.g. 1.0.0+1)."
}

$versionName = $Matches[1]
$buildNumber = $Matches[2]
$versionInfo = "$versionName.$buildNumber"
$bundleBaseName = "CyShineMusic-win-v$versionName-x64"

Write-Host "Packaging Windows release $versionName+$buildNumber..."

if (-not $SkipBuild) {
    Push-Location $repoRoot
    try {
        & flutter build windows --release --obfuscate --split-debug-info=build/symbols/windows "--build-name=$versionName" "--build-number=$buildNumber"
        if ($LASTEXITCODE -ne 0) {
            throw "flutter build windows failed with exit code $LASTEXITCODE."
        }
    }
    finally {
        Pop-Location
    }
}

$releaseDir = Join-Path $repoRoot 'build\windows\x64\runner\Release'
if (-not (Test-Path -LiteralPath $releaseDir)) {
    throw "Windows Release directory not found: $releaseDir"
}

$requiredRelativePaths = @(
    'CyShineMusic.exe',
    'data\app.so',
    'bass.dll',
    'bassalac.dll',
    'bassflac.dll',
    'bssl_dart.dll',
    'temari.dll'
)
foreach ($relPath in $requiredRelativePaths) {
    $fullPath = Join-Path $releaseDir $relPath
    if (-not (Test-Path -LiteralPath $fullPath)) {
        throw "Required release artifact missing: $fullPath"
    }
}

New-Item -ItemType Directory -Path $resolvedOutputDir -Force | Out-Null

$stagingRoot = Join-Path $resolvedOutputDir '_staging'
$stagedBundleDir = Join-Path $stagingRoot $bundleBaseName
if (Test-Path -LiteralPath $stagingRoot) {
    Remove-Item -LiteralPath $stagingRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $stagedBundleDir -Force | Out-Null

$artifacts = New-Object System.Collections.Generic.List[string]

try {
    Copy-Item -Path (Join-Path $releaseDir '*') -Destination $stagedBundleDir -Recurse -Force

    if (-not $NoVcRuntime) {
        $vcRedistDir = Find-VcRedistX64Dir
        if ($vcRedistDir) {
            $crtDlls = @('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')
            foreach ($dllName in $crtDlls) {
                $dllPath = Join-Path $vcRedistDir $dllName
                if (Test-Path -LiteralPath $dllPath) {
                    Copy-Item -LiteralPath $dllPath -Destination (Join-Path $stagedBundleDir $dllName) -Force
                }
                else {
                    Write-Warning "VC++ runtime DLL not found in ${vcRedistDir}: $dllName"
                }
            }
            Write-Host "Bundled MSVC x64 CRT DLLs from: $vcRedistDir"
        }
        else {
            Write-Host 'Note: MSVC x64 CRT redistributable directory not found; skipping VC++ runtime bundling.'
        }
    }

    $portableZipPath = Join-Path $resolvedOutputDir "$bundleBaseName-portable.zip"
    if (Test-Path -LiteralPath $portableZipPath) {
        Remove-Item -LiteralPath $portableZipPath -Force
    }
    Compress-Archive -Path $stagedBundleDir -DestinationPath $portableZipPath -CompressionLevel Optimal
    $artifacts.Add($portableZipPath)

    if (-not $SkipInstaller) {
        $isccPath = Find-InnoSetupCompiler
        if ($isccPath) {
            $issScriptPath = Join-Path $repoRoot 'windows\packaging\CyShineMusic.iss'
            if (-not (Test-Path -LiteralPath $issScriptPath)) {
                throw "Inno Setup script not found: $issScriptPath"
            }
            $chineseLanguagePath = Join-Path $repoRoot 'windows\packaging\ChineseSimplified.isl'
            if (-not (Test-Path -LiteralPath $chineseLanguagePath)) {
                throw "Chinese Simplified Inno Setup language file not found: $chineseLanguagePath"
            }

            $setupBaseName = "$bundleBaseName-setup"
            $setupExePath = Join-Path $resolvedOutputDir "$setupBaseName.exe"
            if (Test-Path -LiteralPath $setupExePath) {
                Remove-Item -LiteralPath $setupExePath -Force
            }

            & $isccPath `
                "/DAppVersion=$versionName" `
                "/DAppVersionInfo=$versionInfo" `
                "/DSourceDir=$stagedBundleDir" `
                "/DOutputDir=$resolvedOutputDir" `
                "/DOutputBaseFilename=$setupBaseName" `
                $issScriptPath
            if ($LASTEXITCODE -ne 0) {
                throw "Inno Setup compiler failed with exit code $LASTEXITCODE."
            }
            if (-not (Test-Path -LiteralPath $setupExePath)) {
                throw "Expected installer was not produced: $setupExePath"
            }
            $artifacts.Add($setupExePath)
        }
        else {
            $msg = 'Inno Setup 6 (ISCC.exe) was not found. Install it with: winget install JRSoftware.InnoSetup'
            if ($RequireInstaller) {
                throw $msg
            }
            Write-Warning $msg
        }
    }
}
finally {
    if (Test-Path -LiteralPath $stagingRoot) {
        Remove-Item -LiteralPath $stagingRoot -Recurse -Force
    }
}

$checksumsPath = Join-Path $resolvedOutputDir "$bundleBaseName-sha256.txt"
$checksumLines = foreach ($artifactPath in $artifacts) {
    $hash = (Get-FileHash -LiteralPath $artifactPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $fileName = [System.IO.Path]::GetFileName($artifactPath)
    "$hash  $fileName"
}
[System.IO.File]::WriteAllLines($checksumsPath, $checksumLines, [System.Text.UTF8Encoding]::new($false))
$artifacts.Add($checksumsPath)

Write-Host ''
Write-Host 'Windows packaging complete:'
foreach ($artifactPath in $artifacts) {
    $info = Get-Item -LiteralPath $artifactPath
    $sizeMb = [Math]::Round($info.Length / 1MB, 2)
    Write-Host ("  - {0} ({1} MB)" -f $info.FullName, $sizeMb)
}
