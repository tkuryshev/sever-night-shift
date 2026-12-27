#Requires -Version 5.1
<#
  Сборка «Север — ночная смена».
  Пример:
    powershell -ExecutionPolicy Bypass -File .\build.ps1 -GodotPath "C:\Инструменты\Godot 4.7.2\Godot_v4.7.2-stable_win64.exe"
#>
param(
    [Parameter(Mandatory = $true)][string]$GodotPath,
    [switch]$SkipTests,
    [switch]$AllowOtherVersion
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
if (-not (Test-Path -LiteralPath $GodotPath -PathType Leaf)) { throw "Не найден Godot: $GodotPath" }
$Godot = (Resolve-Path -LiteralPath $GodotPath).ProviderPath
# У Windows-сборки Godot вывод надёжнее у соседнего *_console.exe
$consoleGodot = $Godot -replace '(?<!_console)\.exe$', '_console.exe'
if (($consoleGodot -ne $Godot) -and (Test-Path -LiteralPath $consoleGodot)) { $Godot = $consoleGodot }

function Invoke-Tool([string]$File, [string[]]$ToolArgs, [string]$Label) {
    Write-Host "== $Label" -ForegroundColor Cyan
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $File
    $psi.Arguments = ($ToolArgs | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $psi.WorkingDirectory = $Root
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $process = [System.Diagnostics.Process]::Start($psi)
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(900000)) { $process.Kill(); throw "$Label : превышено время ожидания" }
    $text = $stdout.Result + $stderr.Result
    Write-Host $text
    if ($process.ExitCode -ne 0) { throw "$Label : код возврата $($process.ExitCode)" }
    if ($text -match 'SCRIPT ERROR|Parse Error|SHADER ERROR') { throw "$Label : в выводе есть ошибки скриптов или шейдеров" }
    return $text
}

$version = (Invoke-Tool $Godot @('--headless', '--version') 'Версия Godot').Trim()
if (($version -notmatch '(^|\n)4\.7\.2\.') -and (-not $AllowOtherVersion)) {
    throw "Нужен Godot 4.7.2 Standard, получено: $version. Для другой версии 4.x добавьте -AllowOtherVersion."
}
if ($version -match 'mono') { throw 'Нужна версия Standard (без .NET).' }

$null = Invoke-Tool $Godot @('--headless', '--path', $Root, '--import') 'Импорт ресурсов'

if (-not $SkipTests) {
    $null = Invoke-Tool $Godot @('--headless', '--path', $Root, '-s', 'res://tests/run_tests.gd') 'Тесты модели снега'
    $null = Invoke-Tool $Godot @('--headless', '--path', $Root, '-s', 'res://tests/smoke_game.gd') 'Сквозной тест игры'
    $null = Invoke-Tool $Godot @('--headless', '--path', $Root, '-s', 'res://tests/test_v2.gd') 'Проверки версии 2'
    $null = Invoke-Tool $Godot @('--headless', '--path', $Root, '-s', 'res://tests/test_fjord.gd') 'Проверки карты Нордвик'
}

$Dist = Join-Path $Root 'dist'
New-Item -ItemType Directory -Force -Path $Dist | Out-Null
$Exe = Join-Path $Dist 'SeverShift.exe'
$Pck = Join-Path $Dist 'SeverShift.pck'
$started = (Get-Date).AddSeconds(-2)
$null = Invoke-Tool $Godot @('--headless', '--path', $Root, '--export-release', 'Windows Desktop', $Exe) 'Экспорт Windows release'

foreach ($file in @($Exe, $Pck)) {
    if (-not (Test-Path -LiteralPath $file)) {
        throw "Нет результата экспорта: $file. Проверьте, что установлены export templates 4.7.2."
    }
    $item = Get-Item -LiteralPath $file
    if ($item.Length -eq 0 -or $item.LastWriteTime -lt $started) { throw "Файл не обновлён: $file" }
}

if (-not $SkipTests) {
    # Собранная игра проходит фиксированный сценарий без окна (около 40 с)
    $null = Invoke-Tool $Exe @('--headless', '--', '--autodrive') 'Автопроезд в собранной игре'
}

Write-Host "Готово: $Exe (рядом обязателен SeverShift.pck)" -ForegroundColor Green
