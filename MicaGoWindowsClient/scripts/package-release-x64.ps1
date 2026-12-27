param(
    [string]$Configuration = "Release",
    [switch]$NoBumpBuild
)

$ErrorActionPreference = "Stop"
$clientRoot = Split-Path -Parent $PSScriptRoot
$solution = Join-Path $clientRoot "micaGO.Windows.sln"
$propsPath = Join-Path $clientRoot "Directory.Build.props"
$source = Join-Path $clientRoot "src\micaGO.App\bin\x64\$Configuration\net10.0-windows10.0.19041.0"
$artifacts = Join-Path $clientRoot "artifacts"
$stage = Join-Path $artifacts "micaGO-release-x64"
$archive = Join-Path $artifacts "micaGO-release-x64.zip"

if (-not $NoBumpBuild -and $env:CI -ne "true" -and (Test-Path -LiteralPath $propsPath)) {
    $propsRaw = Get-Content -LiteralPath $propsPath -Raw
    $match = [regex]::Match($propsRaw, '<MicaGoBuildNumber>(\d+)</MicaGoBuildNumber>')
    if (-not $match.Success) {
        throw "MicaGoBuildNumber is missing from $propsPath"
    }
    $oldBuild = [int]$match.Groups[1].Value
    $newBuild = $oldBuild + 1
    $updated = [regex]::Replace(
        $propsRaw,
        '<MicaGoBuildNumber>\d+</MicaGoBuildNumber>',
        "<MicaGoBuildNumber>$newBuild</MicaGoBuildNumber>",
        1
    )
    Set-Content -LiteralPath $propsPath -Value $updated -NoNewline -Encoding UTF8
    Write-Host "windows: build $oldBuild -> $newBuild"
}

dotnet clean $solution -c $Configuration -p:Platform=x64
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
dotnet build $solution -c $Configuration -p:Platform=x64
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
if (-not (Test-Path (Join-Path $source "micaGO.App.exe"))) {
    throw "Release executable was not produced at $source"
}

New-Item -ItemType Directory -Path $artifacts -Force | Out-Null
if (Test-Path $stage) {
    $stageExecutable = [IO.Path]::GetFullPath((Join-Path $stage "micaGO.App.exe"))
    $stageInUse = @(Get-Process -Name "micaGO.App" -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -and [string]::Equals($_.Path, $stageExecutable, [StringComparison]::OrdinalIgnoreCase)
    }).Count -gt 0
    if ($stageInUse) {
        # Check before removing any files: a failed recursive removal can
        # otherwise delete unlocked assets from a running client's directory.
        $stage = Join-Path $artifacts ("micaGO-release-x64-stage-" + [Guid]::NewGuid().ToString("N"))
    }
    else {
        try { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Stop }
        catch {
            # A locked previous archive can still be preserved independently.
            $stage = Join-Path $artifacts ("micaGO-release-x64-stage-" + [Guid]::NewGuid().ToString("N"))
        }
    }
}
New-Item -ItemType Directory -Path $stage | Out-Null

# A previous RID publish can leave a self-contained win-x64 child folder under
# the normal build output. That publish path produces incompatible Page XBFs,
# so it must never leak into the tested archive.
Get-ChildItem -LiteralPath $source -Force |
    Where-Object Name -ne "win-x64" |
    Copy-Item -Destination $stage -Recurse -Force

# SQLite ships native libraries for every supported platform. This archive is
# explicitly x64 Windows, so retain only the matching runtime asset directory.
$runtimeRoot = Join-Path $stage "runtimes"
if (Test-Path $runtimeRoot) {
    Get-ChildItem -LiteralPath $runtimeRoot -Directory |
        Where-Object Name -ne "win-x64" |
        Remove-Item -Recurse -Force
}

# WinUI carries MUI resources for many locales. micaGO currently exposes only
# English, Simplified Chinese and Traditional Chinese on Windows.
$structuralDirectories = @("Assets", "Controls", "Microsoft.UI.Xaml", "runtimes", "Styles", "Views")
$keptLocales = @("en-us", "zh-CN", "zh-TW")
Get-ChildItem -LiteralPath $stage -Directory | Where-Object {
    $_.Name -notin $structuralDirectories -and
    $_.Name -notin $keptLocales -and
    $_.Name -match '^[a-z]{2,3}(?:-[A-Za-z0-9]+)+$'
} | Remove-Item -Recurse -Force

Get-ChildItem -LiteralPath $stage -Filter "*.pdb" -File | Remove-Item -Force

$notificationRuntime = Join-Path $stage "Microsoft.WindowsAppRuntime.Insights.Resource.dll"
if (-not (Test-Path -LiteralPath $notificationRuntime)) {
    throw "Windows app-notification runtime resource is missing from the release stage."
}

$flagPngCount = (Get-ChildItem (Join-Path $stage "Assets\FluentFlags") -Filter "*.png" -File).Count
if ($flagPngCount -ne 262) { throw "Expected 262 FluentFlags 3D PNG assets, found $flagPngCount." }
$emoji17Count = (Get-ChildItem (Join-Path $stage "Assets\TwemojiEmoji17") -Filter "*.svg" -File).Count
if ($emoji17Count -ne 163) { throw "Expected 163 Twemoji Emoji 17 SVG assets, found $emoji17Count." }

$stageFiles = @(Get-ChildItem -LiteralPath $stage -Recurse -File)
if ($stageFiles.Count -eq 0) {
    throw "Release stage is empty: $stage"
}

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
if (Test-Path -LiteralPath $archive) { Remove-Item -LiteralPath $archive -Force }
$stageRoot = [IO.Path]::GetFullPath($stage).TrimEnd([char[]]@('\', '/')) + [IO.Path]::DirectorySeparatorChar
$zip = [System.IO.Compression.ZipFile]::Open($archive, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($file in $stageFiles) {
        $fullPath = [IO.Path]::GetFullPath($file.FullName)
        if (-not $fullPath.StartsWith($stageRoot, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Unexpected file outside release stage: $fullPath"
        }
        $relativePath = $fullPath.Substring($stageRoot.Length).Replace('\', '/')
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
            $zip,
            $fullPath,
            "micaGO/$relativePath",
            [System.IO.Compression.CompressionLevel]::Optimal
        ) | Out-Null
    }
}
finally {
    $zip.Dispose()
}

$hash = Get-FileHash -Algorithm SHA256 $archive
[pscustomobject]@{
    Stage = $stage
    Archive = $archive
    Files = $stageFiles.Count
    UncompressedBytes = ($stageFiles | Measure-Object Length -Sum).Sum
    ArchiveBytes = (Get-Item $archive).Length
    Sha256 = $hash.Hash
}
