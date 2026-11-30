param(
    [string]$BuildDir = "$PSScriptRoot/../build/ucrt64/win-release",
    [string]$QtBin = "$(if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { 'D:/Install/MSYS2' })/ucrt64/bin",
    [string]$OutputDir = "$PSScriptRoot/../build/packages"
)

$ErrorActionPreference = 'Stop'
$output = (New-Item -ItemType Directory -Force -Path $OutputDir).FullName
$stage = (New-Item -ItemType Directory -Path (Join-Path $output "stage-$([guid]::NewGuid())")).FullName
$archive = Join-Path $output 'transmissiongui-windows-x64.zip'

try {
    # Та же раскладка, что и в dist/win: windeployqt и копирование зависимостей по PE-импортам.
    & "$PSScriptRoot/deploy-windows.ps1" -BuildDir $BuildDir -QtBin $QtBin -DestDir $stage
    if ($LASTEXITCODE -ne 0) { throw "deploy-windows.ps1 exited with code $LASTEXITCODE" }
    Compress-Archive -Path "$stage/*" -DestinationPath $archive -Force
    Write-Output "Portable archive $archive"
} finally {
    if ($stage.StartsWith($output + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
