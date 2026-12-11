param(
    [Parameter(Mandatory = $true)][string]$CompilerPath,
    [string]$RuntimeDirectory = '',
    [string]$Version = '',
    [string]$OutputDirectory = ''
)

$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Release packaging runs only in GitHub Actions.' }
$projectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../..'))
$source = Join-Path $projectRoot 'build/windows/x64/runner/Release'
if (!(Test-Path -LiteralPath (Join-Path $source 'piliplus.exe'))) {
    throw 'Build the Windows x64 release application before packaging.'
}
if (!(Test-Path -LiteralPath $CompilerPath -PathType Leaf)) { throw 'Inno Setup compiler not found.' }
if (!$RuntimeDirectory) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    $installation = (& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath).Trim()
    if (!$installation) { throw 'Visual C++ redistributable files not found; specify -RuntimeDirectory.' }
    $redist = Join-Path $installation 'VC/Redist/MSVC'
    $candidates = Get-ChildItem -LiteralPath $redist -Directory | Where-Object Name -match '^\d+\.' | Sort-Object { [version]$_.Name } -Descending
    foreach ($candidate in $candidates) {
        $runtime = Get-ChildItem -LiteralPath (Join-Path $candidate.FullName 'x64') -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($runtime) { $RuntimeDirectory = $runtime.FullName; break }
    }
}
foreach ($required in @('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')) {
    if (!(Test-Path -LiteralPath (Join-Path $RuntimeDirectory $required))) { throw "Missing Visual C++ runtime: $required" }
}
Get-ChildItem -LiteralPath $RuntimeDirectory -File -Filter '*.dll' | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $source $_.Name)
}
if (!$Version) {
    $definition = Select-String -LiteralPath (Join-Path $projectRoot 'pubspec.yaml') -Pattern '^version:\s*(\d+\.\d+\.\d+)'
    $Version = $definition.Matches[0].Groups[1].Value
}
if ($Version -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') { throw 'A numeric Windows version is required.' }
if (!$OutputDirectory) { $OutputDirectory = Join-Path $projectRoot 'build/delivery' }
$output = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Force -Path $output | Out-Null
$config = @{}
foreach ($line in (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'make_config.yaml'))) {
    if ($line -match '^([a-z_]+):\s+([^#]+)$') { $config[$matches[1]] = $matches[2].Trim() }
}
$filename = "PiliPlusTogether_windows_${Version}_x64_setup"
$values = @{
    APP_ID = '6bcb29ec-2b3e-4c30-88d7-50d6c573b132'
    APP_VERSION = $Version
    DISPLAY_NAME = 'PiliPlus Together'
    PUBLISHER_NAME = 'Well2333'
    PUBLISHER_URL = 'https://github.com/Well2333/PiliPlus'
    INSTALL_DIR_NAME = '{autopf}\PiliPlus Together'
    OUTPUT_BASE_FILENAME = $filename
    SETUP_ICON_FILE = Join-Path $projectRoot $config.setup_icon_file
    PRIVILEGES_REQUIRED = $config.privileges_required
    EXECUTABLE_NAME = 'piliplus.exe'
    SOURCE_DIR = $source
}
$script = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'inno_setup.iss')
foreach ($entry in $values.GetEnumerator()) { $script = $script.Replace('{{' + $entry.Key + '}}', $entry.Value) }
if ($script -match '\{\{[A-Z_]+\}\}') { throw 'Unresolved installer template value.' }
$language = Join-Path $PSScriptRoot 'ChineseSimplified.isl'
$script = $script.Replace('compiler:Languages\ChineseSimplified.isl', $language)
$generatedDirectory = Join-Path $projectRoot 'build/installer'
New-Item -ItemType Directory -Force -Path $generatedDirectory | Out-Null
$generated = Join-Path $generatedDirectory 'piliplus-together-ci.iss'
Set-Content -LiteralPath $generated -Value $script -Encoding utf8
Copy-Item -LiteralPath (Join-Path $projectRoot 'LICENSE') -Destination (Join-Path $source 'LICENSE.txt')
& $CompilerPath "/O$output" $generated
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed with exit code $LASTEXITCODE" }
$portable = Join-Path $output "PiliPlusTogether_windows_${Version}_x64_portable.zip"
Compress-Archive -LiteralPath $source -DestinationPath $portable -Force
Get-FileHash -LiteralPath (Join-Path $output "$filename.exe"), $portable -Algorithm SHA256
