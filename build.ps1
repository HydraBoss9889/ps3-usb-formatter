# Construye PS3_USB_Formatter.exe a partir del script y el launcher C#.

[CmdletBinding()]
param(
    [string]$Output = '',
    [switch]$Test
)

$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
if (-not $Output) {
    $Output = Join-Path $root 'PS3_USB_Formatter.exe'
}

$script = Join-Path $root 'PS3_USB_Formatter.ps1'
$source = Join-Path $root 'src\launcher\Program.cs'
$icon = Join-Path $root 'src\launcher\app.ico'

foreach ($file in @($script, $source, $icon)) {
    if (-not (Test-Path -LiteralPath $file)) {
        throw "Falta el archivo necesario: $file"
    }
}

$cscCandidates = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
)
$csc = $cscCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $csc) {
    throw 'No se encontro csc.exe de .NET Framework 4.x. Instale .NET Framework 4.8.'
}

$cscArgs = @(
    '/nologo',
    '/target:winexe',
    '/optimize+',
    "/out:$Output",
    "/win32icon:$icon",
    "/resource:$script,PS3_USB_Formatter.ps1",
    '/r:System.Windows.Forms.dll',
    $source
)

Write-Host "Compilando con $csc ..."
& $csc $cscArgs
if ($LASTEXITCODE -ne 0) {
    throw "La compilacion fallo (codigo $LASTEXITCODE)."
}

# Verifica que el script embebido sea identico al archivo fuente.
$assembly = [System.Reflection.Assembly]::LoadFile($Output)
$stream = $assembly.GetManifestResourceStream('PS3_USB_Formatter.ps1')
if (-not $stream) {
    throw 'El ejecutable no contiene el recurso PS3_USB_Formatter.ps1.'
}
$memory = New-Object System.IO.MemoryStream
$stream.CopyTo($memory)
$embedded = $memory.ToArray()
$sourceBytes = [System.IO.File]::ReadAllBytes($script)
$sha = [System.Security.Cryptography.SHA256]::Create()
$embeddedHash = [BitConverter]::ToString($sha.ComputeHash($embedded))
$sourceHash = [BitConverter]::ToString($sha.ComputeHash($sourceBytes))
if ($embeddedHash -ne $sourceHash) {
    throw 'El script embebido no coincide con PS3_USB_Formatter.ps1.'
}

Write-Host "OK: $Output"
Write-Host "Tamano: $((Get-Item -LiteralPath $Output).Length) bytes"

if ($Test) {
    & (Join-Path $root 'tests\Test-Project.ps1') -IncludeUi
}
