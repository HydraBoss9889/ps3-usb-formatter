# Pruebas del proyecto: sintaxis, BOM, self-test y (opcional) interfaz.

[CmdletBinding()]
param(
    [switch]$IncludeUi
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$script = Join-Path $root 'PS3_USB_Formatter.ps1'

if (-not (Test-Path -LiteralPath $script)) {
    throw "No se encontro $script"
}

# 1. Sintaxis
$tokens = $null
$errors = $null
[System.Management.Automation.Language.Parser]::ParseFile($script, [ref]$tokens, [ref]$errors) | Out-Null
if ($errors.Count -gt 0) {
    $detail = ($errors | ForEach-Object { $_.Message }) -join '; '
    throw "Errores de sintaxis: $detail"
}
Write-Host 'PARSE_OK'

# 2. BOM UTF-8 (necesario para los acentos en Windows PowerShell 5.1)
$bytes = [System.IO.File]::ReadAllBytes($script)
if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) {
    throw 'PS3_USB_Formatter.ps1 debe guardarse como UTF-8 con BOM.'
}
Write-Host 'EF BB BF'

# 3. Pruebas internas del script
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script -SelfTest
if ($LASTEXITCODE -ne 0) {
    throw "SelfTest fallo (codigo $LASTEXITCODE)."
}

# 4. Pruebas de interfaz (se pueden omitir en entornos sin escritorio)
if ($IncludeUi) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script -UiTest
    if ($LASTEXITCODE -ne 0) {
        throw "UiTest fallo (codigo $LASTEXITCODE)."
    }
}

Write-Host 'TESTS_OK'
