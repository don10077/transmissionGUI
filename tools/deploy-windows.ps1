param(
    [string]$BuildDir = "$PSScriptRoot/../build/ucrt64/win-release",
    [string]$QtBin = "$(if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { 'D:/Install/MSYS2' })/ucrt64/bin",
    [Parameter(Mandatory = $true)][string]$DestDir
)

# Раскладывает собранное приложение в одну папку вместе со всем, что нужно для запуска
# без MSYS2 и без правки PATH: DLL Qt и MinGW/OpenSSL, плагины Qt (platforms, styles,
# imageformats, iconengines, tls) и переводы стандартных кнопок Qt.
#
# Использование (из build.cmd и CI):
#   powershell -File tools/deploy-windows.ps1 -BuildDir build/ucrt64/win-release `
#       -QtBin D:/Install/MSYS2/ucrt64/bin -DestDir dist/win

$ErrorActionPreference = 'Stop'
$qtTools = (Resolve-Path -LiteralPath $QtBin).Path
$app = (Resolve-Path -LiteralPath "$BuildDir/app/TransmissionGUI.exe").Path
$dest = [IO.Path]::GetFullPath($DestDir)
$oldPath = $env:Path

try {
    $env:Path = "$qtTools;$oldPath"

    # dist — результат сборки: очищаем каталог, чтобы в нём не остались библиотеки
    # от прошлых версий. Если приложение запущено из этой папки, файлы заняты.
    if (Test-Path -LiteralPath $dest) {
        try {
            Remove-Item -LiteralPath $dest -Recurse -Force
        } catch {
            throw "Cannot clean ${dest}: close TransmissionGUI running from this folder and retry. $($_.Exception.Message)"
        }
    }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null

    Copy-Item -LiteralPath $app -Destination (Join-Path $dest 'TransmissionGUI.exe')
    Copy-Item -LiteralPath "$PSScriptRoot/../LICENSE" -Destination $dest

    & "$qtTools/windeployqt.exe" --release --no-translations --no-compiler-runtime --force-openssl --include-plugins qwindows,qoffscreen (Join-Path $dest 'TransmissionGUI.exe')
    if ($LASTEXITCODE -ne 0) { throw "windeployqt exited with code $LASTEXITCODE" }

    # windeployqt объединяет каталоги в qt_ru.qm, а приложение загружает qtbase_ru.qm.
    $qtTranslations = & "$qtTools/qtpaths6.exe" --query QT_INSTALL_TRANSLATIONS
    if ($LASTEXITCODE -ne 0 -or !$qtTranslations) { throw 'Could not locate Qt translations' }
    $translations = (New-Item -ItemType Directory -Path "$dest/translations").FullName
    Copy-Item -LiteralPath "$qtTranslations/qtbase_ru.qm" -Destination $translations

    # Qt can load OpenSSL without listing it in the PE imports.
    $opensslVersion = & "$qtTools/openssl.exe" version | Select-Object -First 1
    if ($LASTEXITCODE -ne 0 -or $opensslVersion -notmatch '^OpenSSL (\d+)\.') {
        throw "Could not determine the OpenSSL version in $qtTools"
    }
    $opensslMajor = $Matches[1]
    foreach ($name in "libssl-$opensslMajor-x64.dll", "libcrypto-$opensslMajor-x64.dll") {
        Copy-Item -LiteralPath "$qtTools/$name" -Destination $dest
    }

    # Follow PE imports for the app, plugins and all deployed libraries.
    $pending = [Collections.Generic.Queue[string]]::new()
    Get-ChildItem -LiteralPath $dest -Recurse -File |
        Where-Object Extension -in '.exe', '.dll' |
        ForEach-Object { $pending.Enqueue($_.FullName) }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    while ($pending.Count -gt 0) {
        $binary = $pending.Dequeue()
        if (!$seen.Add($binary)) { continue }
        $imports = & "$qtTools/objdump.exe" -p $binary
        if ($LASTEXITCODE -ne 0) { throw "objdump could not read $binary" }
        foreach ($line in $imports) {
            if ($line -notmatch '^\s+DLL Name:\s+(\S+)') { continue }
            $dll = $Matches[1]
            if (Test-Path -LiteralPath "$dest/$dll") { continue }
            if (Test-Path -LiteralPath "$qtTools/$dll") {
                Copy-Item -LiteralPath "$qtTools/$dll" -Destination $dest
                $pending.Enqueue("$dest/$dll")
            } elseif ($dll -notmatch '^(api-ms-|ext-ms-)' -and
                      !(Test-Path -LiteralPath "$env:SystemRoot/System32/$dll")) {
                throw "Missing runtime dependency $dll for $binary"
            }
        }
    }
    $dllCount = (Get-ChildItem -LiteralPath $dest -Recurse -File -Filter '*.dll' | Measure-Object).Count
    Write-Output "Deployed to $dest ($dllCount DLL)"
} finally {
    $env:Path = $oldPath
}
