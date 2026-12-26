#Requires -Version 5.1
# Запуск проекта без экспорта:  powershell -ExecutionPolicy Bypass -File .\run.ps1 -GodotPath "C:\...\Godot.exe"
param([Parameter(Mandatory = $true)][string]$GodotPath)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $GodotPath -PathType Leaf)) { throw "Не найден Godot: $GodotPath" }
# Первый запуск: создать кэш импорта
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot '.godot'))) {
    Start-Process -FilePath $GodotPath -ArgumentList "--headless --path `"$PSScriptRoot`" --import" -Wait -NoNewWindow
}
Start-Process -FilePath $GodotPath -ArgumentList "--path `"$PSScriptRoot`""
