<#
.SYNOPSIS
    PS3 USB Formatter - Prepara pendrives y discos USB para PlayStation 3.

.DESCRIPTION
    Crea una tabla de particiones MBR, una particion primaria FAT32 y opcionalmente
    una segunda particion exFAT para uso en PC. Incluye una herramienta para dividir
    archivos PKG/ISO mayores de 4 GB para poder copiarlos a FAT32.

.NOTES
    Requiere Windows 10/11 y permisos de Administrador.
    Version 0.1
#>

param(
    [switch]$SelfTest,
    [switch]$UiTest,
    [string]$LogFile
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Version = '0.1'
$script:Fat32MaxClusters = 4177917
$script:ChunkSize = 4294967294
$script:busy = $false
$script:logBox = $null
$script:progressBar = $null
$script:statusLabel = $null
$script:LogFile = $null
$script:LogFileParam = $LogFile
try {
    if ($LogFile) {
        $script:LogFile = [System.IO.Path]::GetFullPath($LogFile)
    } elseif ($PSScriptRoot) {
        $script:LogFile = Join-Path $PSScriptRoot 'PS3_USB_Formatter_log.txt'
    }
} catch { }

# ---------------------------------------------------------------------------
# Utilidades generales
# ---------------------------------------------------------------------------

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Ensure-Admin {
    if (Test-IsAdmin) { return }

    $scriptPath = $PSCommandPath
    if (-not $scriptPath) { $scriptPath = $MyInvocation.MyCommand.Path }
    if (-not $scriptPath) {
        [System.Windows.Forms.MessageBox]::Show(
            'No se pudo determinar la ruta del script para elevar permisos. Abra PowerShell como Administrador y ejecute el script manualmente.',
            'PS3 USB Formatter', 'OK', 'Error') | Out-Null
        exit 1
    }

    try {
        $arguments = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $scriptPath
        if ($script:LogFileParam) {
            $arguments += ' -LogFile "{0}"' -f $script:LogFileParam
        }
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $arguments | Out-Null
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            "Se requieren permisos de Administrador para formatear discos.`n`n$($_.Exception.Message)",
            'PS3 USB Formatter', 'OK', 'Error') | Out-Null
    }
    exit
}

function Format-Bytes {
    param([uint64]$Bytes)
    if ($Bytes -ge 1TB) {
        return ('{0:N2} TB ({1:N0} GB)' -f ($Bytes / 1TB), ($Bytes / 1GB))
    }
    if ($Bytes -ge 1GB) {
        return ('{0:N2} GB' -f ($Bytes / 1GB))
    }
    if ($Bytes -ge 1MB) {
        return ('{0:N2} MB' -f ($Bytes / 1MB))
    }
    return "$Bytes bytes"
}

function Get-RecommendedAllocationUnit {
    param([uint64]$PartitionBytes)

    $size32K = 32768
    $size64K = 65536
    $clusters32 = [math]::Ceiling([double]$PartitionBytes / $size32K)
    $clusters64 = [math]::Ceiling([double]$PartitionBytes / $size64K)

    if ($clusters32 -le $script:Fat32MaxClusters) {
        return [PSCustomObject]@{
            Bytes    = $size32K
            Label    = '32 KB'
            Clusters = [uint64]$clusters32
            Warning  = $null
        }
    }

    if ($clusters64 -le $script:Fat32MaxClusters) {
        return [PSCustomObject]@{
            Bytes    = $size64K
            Label    = '64 KB'
            Clusters = [uint64]$clusters64
            Warning  = 'La particion supera el tamano comodo para 32 KB. Se usara 64 KB. La PS3 suele aceptarlo, pero 32 KB es mas compatible; si puede, use una particion de 128 GB o menos.'
        }
    }

    return [PSCustomObject]@{
        Bytes    = $size64K
        Label    = '64 KB'
        Clusters = [uint64]$clusters64
        Warning  = 'La particion es muy grande para FAT32 con las herramientas estandar de Windows. Puede fallar. Si ocurre, reduzca la particion (por ejemplo, 2000 GB o menos) o use una herramienta como GUIFormat.'
    }
}

function Write-Log {
    param([string]$Text)
    $line = '[' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '] ' + $Text
    if ($script:LogFile) {
        try {
            Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
        } catch { }
    }
    if ($null -eq $script:logBox) {
        Write-Host $line
        return
    }
    try {
        $script:logBox.AppendText($line + [Environment]::NewLine)
        $script:logBox.SelectionStart = $script:logBox.TextLength
        $script:logBox.ScrollToCaret()
        [System.Windows.Forms.Application]::DoEvents()
    } catch {
        Write-Host $line
    }
}

function Set-Progress {
    param(
        [int]$Percent,
        [string]$Text
    )

    if ($Percent -lt 0) { $Percent = 0 }
    if ($Percent -gt 100) { $Percent = 100 }

    if ($script:statusLabel) {
        try { $script:statusLabel.Text = $Text } catch { }
    }
    if ($script:progressBar) {
        try {
            $script:progressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
            $script:progressBar.Value = $Percent
            if ($Text) { $script:progressBar.Tag = $Text }
        } catch { }
    }
    try { [System.Windows.Forms.Application]::DoEvents() } catch { }
}

function Set-ProgressBusy {
    param([string]$Text)

    if ($script:statusLabel) {
        try { $script:statusLabel.Text = $Text } catch { }
    }
    if ($script:progressBar) {
        try {
            $script:progressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
            $script:progressBar.MarqueeAnimationSpeed = 25
        } catch { }
    }
    try { [System.Windows.Forms.Application]::DoEvents() } catch { }
}

function Reset-Progress {
    param([string]$Text = 'Listo.')
    if ($script:progressBar) {
        try {
            $script:progressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
            $script:progressBar.Value = 0
        } catch { }
    }
    if ($script:statusLabel) {
        try { $script:statusLabel.Text = $Text } catch { }
    }
    try { [System.Windows.Forms.Application]::DoEvents() } catch { }
}

function Get-UsbDisks {
    $result = New-Object System.Collections.Generic.List[object]
    $seen = @{}

    # Fuente principal: CIM, que identifica bien los discos conectados por USB.
    try {
        $cimDisks = Get-CimInstance Win32_DiskDrive -ErrorAction Stop |
            Where-Object {
                $_.InterfaceType -eq 'USB' -or
                $_.PNPDeviceID -match 'USBSTOR'
            }

        foreach ($c in $cimDisks) {
            $number = [int]$c.Index
            if ($seen.ContainsKey($number)) { continue }

            $disk = $null
            try { $disk = Get-Disk -Number $number -ErrorAction Stop } catch { }

            if ($disk) {
                $result.Add([PSCustomObject]@{
                    Number             = $number
                    FriendlyName       = if ($disk.FriendlyName) { $disk.FriendlyName } else { $c.Model }
                    Size               = [uint64]$disk.Size
                    PartitionStyle     = [string]$disk.PartitionStyle
                    BusType            = [string]$disk.BusType
                    IsSystem           = [bool]$disk.IsSystem
                    IsBoot             = [bool]$disk.IsBoot
                    IsReadOnly         = [bool]$disk.IsReadOnly
                    OperationalStatus  = [string]$disk.OperationalStatus
                    LogicalSectorSize  = [int]$disk.LogicalSectorSize
                    PhysicalSectorSize = [int]$disk.PhysicalSectorSize
                    SerialNumber       = [string]$disk.SerialNumber
                    Path               = [string]$disk.Path
                    IsUsb              = $true
                })
            } else {
                $result.Add([PSCustomObject]@{
                    Number             = $number
                    FriendlyName       = [string]$c.Model
                    Size               = [uint64]$c.Size
                    PartitionStyle     = 'Desconocido'
                    BusType            = 'USB'
                    IsSystem           = $false
                    IsBoot             = $false
                    IsReadOnly         = $false
                    OperationalStatus  = [string]$c.Status
                    LogicalSectorSize  = 512
                    PhysicalSectorSize = 512
                    SerialNumber       = [string]$c.SerialNumber
                    Path               = [string]$c.DeviceID
                    IsUsb              = $true
                })
            }
            $seen[$number] = $true
        }
    } catch {
        Write-Log "No se pudo consultar Win32_DiskDrive: $($_.Exception.Message)"
    }

    # Complemento: discos que Get-Disk marque como USB aunque CIM no los liste.
    try {
        $usbDisks = Get-Disk -ErrorAction Stop | Where-Object { $_.BusType -eq 'USB' }
        foreach ($disk in $usbDisks) {
            $number = [int]$disk.Number
            if ($seen.ContainsKey($number)) { continue }
            $result.Add([PSCustomObject]@{
                Number             = $number
                FriendlyName       = [string]$disk.FriendlyName
                Size               = [uint64]$disk.Size
                PartitionStyle     = [string]$disk.PartitionStyle
                BusType            = [string]$disk.BusType
                IsSystem           = [bool]$disk.IsSystem
                IsBoot             = [bool]$disk.IsBoot
                IsReadOnly         = [bool]$disk.IsReadOnly
                OperationalStatus  = [string]$disk.OperationalStatus
                LogicalSectorSize  = [int]$disk.LogicalSectorSize
                PhysicalSectorSize = [int]$disk.PhysicalSectorSize
                SerialNumber       = [string]$disk.SerialNumber
                Path               = [string]$disk.Path
                IsUsb              = $true
            })
            $seen[$number] = $true
        }
    } catch { }

    return @($result | Sort-Object Number)
}

function Build-PrepareMbrScript {
    param([int]$DiskNumber)

    # Deja el disco completamente vacio y con tabla MBR. Sirve tanto para GPT
    # como para MBR antiguo o discos con particiones ocultas/protegidas.
    return @(
        "select disk $DiskNumber",
        'attributes disk clear readonly noerr',
        'online disk noerr',
        'clean',
        'convert mbr',
        'exit'
    )
}

function Build-DiskpartScript {
    param($Plan, [switch]$SkipPrepare)

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("select disk $($Plan.DiskNumber)")
    if (-not $SkipPrepare) {
        $lines.Add('attributes disk clear readonly noerr')
        $lines.Add('online disk noerr')
        $lines.Add('clean')
        $lines.Add('convert mbr')
    }

    if ($Plan.UseAll) {
        $lines.Add('create partition primary')
    } else {
        $lines.Add("create partition primary size=$($Plan.PartMB)")
    }

    $lines.Add('select partition 1')
    $lines.Add("format fs=fat32 unit=$($Plan.AllocBytes) quick label=$($Plan.Label) override")
    $lines.Add('assign')
    $lines.Add('exit')
    return @($lines)
}

function Build-SecondPartitionScript {
    param($Plan)

    return @(
        "select disk $($Plan.DiskNumber)",
        'create partition primary',
        'select partition 2',
        "format fs=exfat unit=32768 quick label=$($Plan.SecondLabel) override",
        'assign',
        'exit'
    )
}

function Invoke-DiskpartScript {
    param([string[]]$Lines)

    $tempFile = Join-Path $env:TEMP ('ps3_diskpart_' + [guid]::NewGuid().ToString() + '.txt')
    $proc = $null
    try {
        [System.IO.File]::WriteAllLines($tempFile, $Lines, [System.Text.Encoding]::ASCII)
        Write-Log "Ejecutando DiskPart (script temporal: $tempFile)"

        # Se lanza como proceso aparte y se refresca la interfaz mientras corre,
        # para que la barra de progreso animada no se congele.
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'diskpart.exe'
        $psi.Arguments = '/s "{0}"' -f $tempFile
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.WorkingDirectory = $env:TEMP

        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        if (-not $proc.Start()) { throw 'No se pudo iniciar DiskPart.' }

        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()

        while (-not $proc.HasExited) {
            try { [System.Windows.Forms.Application]::DoEvents() } catch { }
            Start-Sleep -Milliseconds 120
        }
        $proc.WaitForExit()
        $exitCode = $proc.ExitCode

        $outText = ''
        $errText = ''
        try { $outText = $outTask.Result } catch { }
        try { $errText = $errTask.Result } catch { }
        $output = (($outText, $errText) -join "`r`n").Trim()
        if ($output.Length -gt 0) { Write-Log $output }

        $errorPattern = 'Virtual Disk Service error|DiskPart has encountered an error|DiskPart error|El servicio de disco virtual|error de DiskPart|Acceso denegado|Access is denied|The disk is in use|El disco esta en uso|no se puede|No se puede|no tiene espacio|not enough space|is write protected|protegido contra escritura|failed|Failed|denied'
        if ($exitCode -ne 0 -or $output -match $errorPattern) {
            throw "DiskPart no pudo completar la operacion (codigo $exitCode). Revise el registro."
        }
        return $output
    } finally {
        if ($proc) { try { $proc.Dispose() } catch { } }
        Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
    }
}

function Ensure-DriveLetter {
    param(
        [int]$DiskNumber,
        [int]$PartitionNumber
    )

    $partition = Get-Partition -DiskNumber $DiskNumber -PartitionNumber $PartitionNumber -ErrorAction SilentlyContinue
    if (-not $partition) { return $null }
    if ($partition.DriveLetter) { return [char]$partition.DriveLetter }

    $used = @(Get-Volume -ErrorAction SilentlyContinue |
        Where-Object { $_.DriveLetter } |
        ForEach-Object { [char]$_.DriveLetter })

    $letter = 68..90 |
        ForEach-Object { [char]$_ } |
        Where-Object { $_ -notin $used } |
        Select-Object -First 1

    if (-not $letter) {
        throw 'No hay letras de unidad disponibles. Libere una letra y vuelva a intentar.'
    }

    $null = Set-Partition -DiskNumber $DiskNumber -PartitionNumber $PartitionNumber -NewDriveLetter $letter -ErrorAction Stop
    Start-Sleep -Milliseconds 800
    return [char]$letter
}

function Get-PartitionVolume {
    param(
        [int]$DiskNumber,
        [int]$PartitionNumber,
        [int]$Retries = 8
    )

    for ($i = 0; $i -lt $Retries; $i++) {
        try {
            $letter = Ensure-DriveLetter -DiskNumber $DiskNumber -PartitionNumber $PartitionNumber
            if ($letter) {
                $volume = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
                if ($volume) { return $volume }
            }
        } catch {
            if ($i -eq ($Retries - 1)) { throw }
        }
        Start-Sleep -Milliseconds 500
    }
    return $null
}

function Test-FormattedVolume {
    param(
        [char]$DriveLetter,
        [int]$ExpectedAllocBytes
    )

    $warnings = New-Object System.Collections.Generic.List[string]
    $result = [PSCustomObject]@{
        ClusterBytes = 0
        CanWrite     = $false
        Warnings     = $warnings
    }

    $cimVolume = $null
    try {
        $filter = "DriveLetter='{0}:'" -f $DriveLetter
        $cimVolume = Get-CimInstance Win32_Volume -Filter $filter -ErrorAction Stop | Select-Object -First 1
    } catch { }

    if ($cimVolume -and $cimVolume.BlockSize) {
        $result.ClusterBytes = [int]$cimVolume.BlockSize
        if ($ExpectedAllocBytes -gt 0 -and $result.ClusterBytes -ne $ExpectedAllocBytes) {
            $warnings.Add("El tamano de asignacion real ($([math]::Round($result.ClusterBytes / 1024)) KB) no coincide con el solicitado ($([math]::Round($ExpectedAllocBytes / 1024)) KB).")
        }
    } else {
        $warnings.Add('Windows no pudo confirmar el tamano de asignacion del volumen.')
    }

    $root = '{0}:\' -f $DriveLetter
    $testPath = Join-Path $root ('ps3_test_' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        $payload = [System.Text.Encoding]::ASCII.GetBytes('PS3USB-TEST-' + ('X' * 65500))
        [System.IO.File]::WriteAllBytes($testPath, $payload)
        $readBack = [System.IO.File]::ReadAllBytes($testPath)
        $result.CanWrite = ($readBack.Length -eq $payload.Length)
        if (-not $result.CanWrite) {
            $warnings.Add('La prueba de escritura/lectura no devolvio los datos esperados.')
        }
    } catch {
        $warnings.Add("No se pudo escribir un archivo de prueba: $($_.Exception.Message)")
    } finally {
        try {
            if (Test-Path -LiteralPath $testPath) {
                Remove-Item -LiteralPath $testPath -Force -ErrorAction SilentlyContinue
            }
        } catch { }
    }

    return $result
}

# ---------------------------------------------------------------------------
# Autotest sin interfaz (util para verificar la instalacion)
# ---------------------------------------------------------------------------

function Invoke-SelfTest {
    $failures = New-Object System.Collections.Generic.List[string]

    function Assert-Equal {
        param($Name, $Actual, $Expected)
        if ("$Actual" -ne "$Expected") {
            $failures.Add("$Name => esperado '$Expected', obtenido '$Actual'")
        } else {
            Write-Host "OK: $Name"
        }
    }

    if ((Format-Bytes 68719476736) -notmatch '^64[.,]00 GB$') {
        $failures.Add("Format-Bytes 64 GB => obtenido '$(Format-Bytes 68719476736)'")
    } else {
        Write-Host 'OK: Format-Bytes 64 GB'
    }
    Assert-Equal '32 GB usa 32 KB' (Get-RecommendedAllocationUnit 34359738368).Label '32 KB'
    Assert-Equal '64 GB usa 32 KB' (Get-RecommendedAllocationUnit 68719476736).Label '32 KB'
    Assert-Equal '200 GB usa 64 KB' (Get-RecommendedAllocationUnit 214748364800).Label '64 KB'
    Assert-Equal '500 GB advierte' ([bool](Get-RecommendedAllocationUnit 536870912000).Warning) 'True'

    $plan = [PSCustomObject]@{
        DiskNumber     = 3
        UseAll         = $false
        PartMB         = 32768
        AllocBytes     = 32768
        Label          = 'PS3USB'
        SecondPartition = $false
        SecondLabel    = 'PS3DATA'
    }
    $lines = Build-DiskpartScript $plan
    Assert-Equal 'MBR' ([bool]($lines -contains 'convert mbr')) 'True'
    Assert-Equal 'FAT32 32KB' ([bool]($lines -contains 'format fs=fat32 unit=32768 quick label=PS3USB override')) 'True'
    Assert-Equal 'Tamano de particion' ([bool]($lines -contains 'create partition primary size=32768')) 'True'

    $second = Build-SecondPartitionScript $plan
    Assert-Equal 'Segunda particion exFAT' ([bool]($second -contains 'format fs=exfat unit=32768 quick label=PS3DATA override')) 'True'

    $prepare = Build-PrepareMbrScript -DiskNumber 3
    Assert-Equal 'Preparacion limpia el disco' ([bool]($prepare -contains 'clean')) 'True'
    Assert-Equal 'Preparacion convierte a MBR' ([bool]($prepare -contains 'convert mbr')) 'True'
    $skip = Build-DiskpartScript $plan -SkipPrepare
    Assert-Equal 'SkipPrepare no repite clean' ([bool]($skip -contains 'clean')) 'False'

    try {
        $selfCode = Get-Content -LiteralPath $PSCommandPath -Raw
        $badEnum = [regex]::IsMatch($selfCode, "'MessageBoxDefaultButton\d")
        Assert-Equal 'Sin enumeradores MessageBox invalidos' (-not $badEnum) 'True'
    } catch { }

    $planAll = [PSCustomObject]@{
        DiskNumber      = 4
        UseAll          = $true
        PartMB          = 58683
        AllocBytes      = 32768
        Label           = 'PS3USB'
        SecondPartition = $false
        SecondLabel     = 'PS3DATA'
    }
    $linesAll = Build-DiskpartScript $planAll
    Assert-Equal 'UseAll sin limite de tamano' ([bool]($linesAll -contains 'create partition primary')) 'True'

    $usb = @(Get-UsbDisks)
    Write-Host "Info: discos USB detectados en este equipo: $($usb.Count)"

    if ($failures.Count -gt 0) {
        Write-Host ''
        Write-Host 'FALLOS:' -ForegroundColor Red
        $failures | ForEach-Object { Write-Host " - $_" -ForegroundColor Red }
        exit 1
    }

    Write-Host ''
    Write-Host 'SELF_TEST_OK' -ForegroundColor Green
    exit 0
}

# ---------------------------------------------------------------------------
# Interfaz grafica
# ---------------------------------------------------------------------------

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

trap {
    $fatal = 'Error inesperado: ' + $_.Exception.Message
    try { Write-Log $fatal } catch { }
    try {
        [System.Windows.Forms.MessageBox]::Show(
            $fatal + "`r`n`r`nSe guardo un registro en PS3_USB_Formatter_log.txt junto al programa.",
            'PS3 USB Formatter', 'OK', 'Error') | Out-Null
    } catch { }
    exit 1
}

if ($SelfTest) { Invoke-SelfTest }

if (-not $UiTest) { Ensure-Admin }

[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = "PS3 USB Formatter v$($script:Version) - By HydraBoss9889"
$form.AutoScroll = $true
$form.MinimumSize = New-Object System.Drawing.Size(820, 620)
$form.ClientSize = New-Object System.Drawing.Size(884, 660)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi

$headerPanel = New-Object System.Windows.Forms.Panel
$headerPanel.Location = New-Object System.Drawing.Point(0, 0)
$headerPanel.Size = New-Object System.Drawing.Size(884, 64)
$headerPanel.BackColor = [System.Drawing.Color]::FromArgb(18, 52, 86)
$form.Controls.Add($headerPanel)

$header = New-Object System.Windows.Forms.Label
$header.Text = 'Formateador de USB para PS3'
$header.Font = New-Object System.Drawing.Font('Segoe UI', 17, [System.Drawing.FontStyle]::Bold)
$header.ForeColor = [System.Drawing.Color]::White
$header.AutoSize = $true
$header.Location = New-Object System.Drawing.Point(20, 6)
$headerPanel.Controls.Add($header)

$sub = New-Object System.Windows.Forms.Label
$sub.Text = 'Convierte GPT a MBR, borra todo y crea FAT32 primaria. ATENCION: borra todos los datos.'
$sub.ForeColor = [System.Drawing.Color]::FromArgb(215, 230, 245)
$sub.AutoSize = $true
$sub.Location = New-Object System.Drawing.Point(23, 38)
$headerPanel.Controls.Add($sub)

$authorLabel = New-Object System.Windows.Forms.Label
$authorLabel.Text = 'By HydraBoss9889'
$authorLabel.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$authorLabel.ForeColor = [System.Drawing.Color]::FromArgb(215, 230, 245)
$authorLabel.AutoSize = $true
$authorLabel.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
$authorLabel.Location = New-Object System.Drawing.Point(760, 20)
$headerPanel.Controls.Add($authorLabel)

$diskGroup = New-Object System.Windows.Forms.GroupBox
$diskGroup.Text = '1. Seleccionar pendrive o disco USB'
$diskGroup.Location = New-Object System.Drawing.Point(20, 76)
$diskGroup.Size = New-Object System.Drawing.Size(840, 112)
$form.Controls.Add($diskGroup)

$diskList = New-Object System.Windows.Forms.ComboBox
$diskList.DropDownStyle = 'DropDownList'
$diskList.Location = New-Object System.Drawing.Point(15, 24)
$diskList.Size = New-Object System.Drawing.Size(680, 26)
$diskGroup.Controls.Add($diskList)

$refreshBtn = New-Object System.Windows.Forms.Button
$refreshBtn.Text = 'Actualizar'
$refreshBtn.Location = New-Object System.Drawing.Point(705, 22)
$refreshBtn.Size = New-Object System.Drawing.Size(115, 28)
$diskGroup.Controls.Add($refreshBtn)

$diskInfo = New-Object System.Windows.Forms.Label
$diskInfo.Text = 'Seleccione un disco USB. Solo se muestran dispositivos USB.'
$diskInfo.Location = New-Object System.Drawing.Point(15, 54)
$diskInfo.Size = New-Object System.Drawing.Size(805, 52)
$diskGroup.Controls.Add($diskInfo)

$optGroup = New-Object System.Windows.Forms.GroupBox
$optGroup.Text = '2. Opciones de formato'
$optGroup.Location = New-Object System.Drawing.Point(20, 198)
$optGroup.Size = New-Object System.Drawing.Size(840, 214)
$form.Controls.Add($optGroup)

$useAllRadio = New-Object System.Windows.Forms.RadioButton
$useAllRadio.Text = 'Usar todo el espacio del disco'
$useAllRadio.Location = New-Object System.Drawing.Point(15, 20)
$useAllRadio.AutoSize = $true
$useAllRadio.Checked = $true
$optGroup.Controls.Add($useAllRadio)

$useCustomRadio = New-Object System.Windows.Forms.RadioButton
$useCustomRadio.Text = 'Usar solo una parte (GB):'
$useCustomRadio.Location = New-Object System.Drawing.Point(15, 44)
$useCustomRadio.AutoSize = $true
$optGroup.Controls.Add($useCustomRadio)

$sizeBox = New-Object System.Windows.Forms.NumericUpDown
$sizeBox.Location = New-Object System.Drawing.Point(250, 42)
$sizeBox.Size = New-Object System.Drawing.Size(100, 24)
$sizeBox.Minimum = 1
$sizeBox.Maximum = 2048
$sizeBox.Value = 32
$sizeBox.Enabled = $false
$optGroup.Controls.Add($sizeBox)

$sizeHint = New-Object System.Windows.Forms.Label
$sizeHint.Text = 'GB. La PS3 solo leera la primera particion.'
$sizeHint.Location = New-Object System.Drawing.Point(360, 45)
$sizeHint.Size = New-Object System.Drawing.Size(465, 30)
$optGroup.Controls.Add($sizeHint)

$labelLbl = New-Object System.Windows.Forms.Label
$labelLbl.Text = 'Etiqueta del volumen:'
$labelLbl.Location = New-Object System.Drawing.Point(15, 74)
$labelLbl.AutoSize = $true
$optGroup.Controls.Add($labelLbl)

$labelBox = New-Object System.Windows.Forms.TextBox
$labelBox.Location = New-Object System.Drawing.Point(250, 71)
$labelBox.Size = New-Object System.Drawing.Size(160, 24)
$labelBox.Text = 'PS3USB'
$labelBox.MaxLength = 11
$optGroup.Controls.Add($labelBox)

$labelHint = New-Object System.Windows.Forms.Label
$labelHint.Text = 'Solo letras, numeros, guion y guion bajo. Maximo 11 caracteres.'
$labelHint.Location = New-Object System.Drawing.Point(420, 74)
$labelHint.Size = New-Object System.Drawing.Size(405, 18)
$optGroup.Controls.Add($labelHint)

$allocLbl = New-Object System.Windows.Forms.Label
$allocLbl.Text = 'Tamano de asignacion:'
$allocLbl.Location = New-Object System.Drawing.Point(15, 102)
$allocLbl.AutoSize = $true
$optGroup.Controls.Add($allocLbl)

$allocCombo = New-Object System.Windows.Forms.ComboBox
$allocCombo.DropDownStyle = 'DropDownList'
$allocCombo.Location = New-Object System.Drawing.Point(250, 99)
$allocCombo.Size = New-Object System.Drawing.Size(280, 24)
$allocCombo.Items.AddRange(@(
    'Automatico (recomendado)',
    '32 KB (mejor compatibilidad PS3)',
    '64 KB (para particiones grandes)'
)) | Out-Null
$allocCombo.SelectedIndex = 0
$optGroup.Controls.Add($allocCombo)

$allocHint = New-Object System.Windows.Forms.Label
$allocHint.Text = '32 KB es lo mas compatible. 64 KB se usa en particiones grandes.'
$allocHint.Location = New-Object System.Drawing.Point(540, 102)
$allocHint.Size = New-Object System.Drawing.Size(285, 20)
$optGroup.Controls.Add($allocHint)

$createFoldersBox = New-Object System.Windows.Forms.CheckBox
$createFoldersBox.Text = 'Crear carpetas recomendadas (PS3ISO, GAMES, PKG, UPDATE...)'
$createFoldersBox.Location = New-Object System.Drawing.Point(15, 128)
$createFoldersBox.Size = New-Object System.Drawing.Size(470, 22)
$createFoldersBox.Checked = $true
$optGroup.Controls.Add($createFoldersBox)

$createReadmeBox = New-Object System.Windows.Forms.CheckBox
$createReadmeBox.Text = 'Crear LEEME_PS3.txt con instrucciones'
$createReadmeBox.Location = New-Object System.Drawing.Point(500, 128)
$createReadmeBox.Size = New-Object System.Drawing.Size(320, 22)
$createReadmeBox.Checked = $true
$optGroup.Controls.Add($createReadmeBox)

$secondPartBox = New-Object System.Windows.Forms.CheckBox
$secondPartBox.Text = 'Crear 2a particion exFAT con el espacio restante (solo para PC; la PS3 la ignora)'
$secondPartBox.Location = New-Object System.Drawing.Point(15, 152)
$secondPartBox.Size = New-Object System.Drawing.Size(720, 22)
$secondPartBox.Checked = $false
$secondPartBox.Enabled = $false
$optGroup.Controls.Add($secondPartBox)

$openAfterBox = New-Object System.Windows.Forms.CheckBox
$openAfterBox.Text = 'Abrir la unidad al terminar'
$openAfterBox.Location = New-Object System.Drawing.Point(15, 176)
$openAfterBox.Size = New-Object System.Drawing.Size(250, 22)
$openAfterBox.Checked = $true
$optGroup.Controls.Add($openAfterBox)

$warnLabel = New-Object System.Windows.Forms.Label
$warnLabel.Text = 'FAT32 no admite archivos individuales de mas de 4 GB. Para PKG grandes use el boton "Dividir PKG > 4 GB".'
$warnLabel.Location = New-Object System.Drawing.Point(300, 176)
$warnLabel.Size = New-Object System.Drawing.Size(525, 30)
$warnLabel.ForeColor = [System.Drawing.Color]::FromArgb(150, 75, 0)
$optGroup.Controls.Add($warnLabel)

$actionGroup = New-Object System.Windows.Forms.GroupBox
$actionGroup.Text = '3. Confirmacion y ejecucion'
$actionGroup.Location = New-Object System.Drawing.Point(20, 422)
$actionGroup.Size = New-Object System.Drawing.Size(840, 100)
$form.Controls.Add($actionGroup)

$confirmBox = New-Object System.Windows.Forms.CheckBox
$confirmBox.Text = 'Entiendo que se borraran TODOS los datos y particiones del disco seleccionado.'
$confirmBox.Location = New-Object System.Drawing.Point(15, 18)
$confirmBox.Size = New-Object System.Drawing.Size(560, 22)
$actionGroup.Controls.Add($confirmBox)

$formatBtn = New-Object System.Windows.Forms.Button
$formatBtn.Text = 'Formatear para PS3'
$formatBtn.Location = New-Object System.Drawing.Point(620, 10)
$formatBtn.Size = New-Object System.Drawing.Size(200, 42)
$formatBtn.BackColor = [System.Drawing.Color]::FromArgb(0, 120, 215)
$formatBtn.ForeColor = [System.Drawing.Color]::White
$formatBtn.FlatStyle = 'Flat'
$formatBtn.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$actionGroup.Controls.Add($formatBtn)

$splitBtn = New-Object System.Windows.Forms.Button
$splitBtn.Text = 'Dividir PKG > 4 GB'
$splitBtn.Location = New-Object System.Drawing.Point(620, 58)
$splitBtn.Size = New-Object System.Drawing.Size(200, 30)
$actionGroup.Controls.Add($splitBtn)

$helpBtn = New-Object System.Windows.Forms.Button
$helpBtn.Text = 'Ayuda / requisitos'
$helpBtn.Location = New-Object System.Drawing.Point(15, 60)
$helpBtn.Size = New-Object System.Drawing.Size(150, 30)
$actionGroup.Controls.Add($helpBtn)

$analyzeBtn = New-Object System.Windows.Forms.Button
$analyzeBtn.Text = 'Analizar disco'
$analyzeBtn.Location = New-Object System.Drawing.Point(175, 60)
$analyzeBtn.Size = New-Object System.Drawing.Size(150, 30)
$actionGroup.Controls.Add($analyzeBtn)

$statusLabel = New-Object System.Windows.Forms.Label
$statusLabel.Text = 'Listo. Seleccione un disco y configure las opciones.'
$statusLabel.Location = New-Object System.Drawing.Point(20, 530)
$statusLabel.Size = New-Object System.Drawing.Size(840, 18)
$statusLabel.ForeColor = [System.Drawing.Color]::FromArgb(60, 60, 60)
$form.Controls.Add($statusLabel)
$script:statusLabel = $statusLabel

$progressBar = New-Object System.Windows.Forms.ProgressBar
$progressBar.Location = New-Object System.Drawing.Point(20, 550)
$progressBar.Size = New-Object System.Drawing.Size(840, 16)
$progressBar.Minimum = 0
$progressBar.Maximum = 100
$progressBar.Value = 0
$progressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
$form.Controls.Add($progressBar)
$script:progressBar = $progressBar

$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Multiline = $true
$logBox.ScrollBars = 'Vertical'
$logBox.ReadOnly = $true
$logBox.Location = New-Object System.Drawing.Point(20, 578)
$logBox.Size = New-Object System.Drawing.Size(840, 74)
$logBox.Font = New-Object System.Drawing.Font('Consolas', 9)
$logBox.BackColor = [System.Drawing.Color]::FromArgb(245, 245, 245)
$form.Controls.Add($logBox)
$script:logBox = $logBox

$toolTip = New-Object System.Windows.Forms.ToolTip
$toolTip.AutoPopDelay = 12000
$toolTip.InitialDelay = 400
$toolTip.ReshowDelay = 100
$toolTip.ShowAlways = $true
$toolTip.SetToolTip($diskList, 'Solo aparecen discos conectados por USB. Verifique el modelo, tamano y numero de serie.')
$toolTip.SetToolTip($refreshBtn, 'Vuelve a buscar discos USB conectados.')
$toolTip.SetToolTip($useAllRadio, 'Usa todo el disco en una sola particion FAT32. La PS3 solo lee la primera particion.')
$toolTip.SetToolTip($useCustomRadio, 'Reserva solo una parte del disco para la PS3; el resto puede quedar libre o en una segunda particion.')
$toolTip.SetToolTip($sizeBox, 'Cantidad de GB que tendra la particion FAT32 de la PS3.')
$toolTip.SetToolTip($labelBox, 'Nombre del volumen. Maximo 11 caracteres: letras, numeros, guion y guion bajo.')
$toolTip.SetToolTip($allocCombo, '32 KB es lo mas compatible con la PS3. Automatico elige 32 KB o 64 KB segun el tamano.')
$toolTip.SetToolTip($createFoldersBox, 'Crea PS3, UPDATE, SAVEDATA, PS3ISO, GAMES, PKG, packages y otras carpetas utiles.')
$toolTip.SetToolTip($createReadmeBox, 'Deja un archivo LEEME_PS3.txt con instrucciones dentro del USB.')
$toolTip.SetToolTip($secondPartBox, 'Aprovecha el espacio restante en una particion exFAT para la PC. La PS3 ignora esa segunda particion.')
$toolTip.SetToolTip($openAfterBox, 'Abre la unidad en el Explorador al terminar el formateo.')
$toolTip.SetToolTip($confirmBox, 'Obligatorio. Confirma que entiende que se borraran todos los datos del disco.')
$toolTip.SetToolTip($formatBtn, 'Convierte el disco a MBR y crea la particion FAT32 para la PS3. BORRA TODOS LOS DATOS.')
$toolTip.SetToolTip($splitBtn, 'Divide un PKG o ISO de mas de 4 GB en partes .66600, .66601, etc. para FAT32.')
$toolTip.SetToolTip($analyzeBtn, 'Revisa el disco sin modificar nada: MBR, FAT32, particiones, cluster y PKG en la raiz.')
$toolTip.SetToolTip($helpBtn, 'Requisitos de la PS3, limites de FAT32 y que hacer si no reconoce el USB.')

# ---------------------------------------------------------------------------
# Logica de la interfaz
# ---------------------------------------------------------------------------

$script:diskMap = @()

function Refresh-DiskList {
    $diskList.BeginUpdate()
    try {
        $diskList.Items.Clear()
        $script:diskMap = @()
        $disks = @(Get-UsbDisks)
        foreach ($d in $disks) {
            $sizeText = Format-Bytes ([uint64]$d.Size)
            $name = if ($d.FriendlyName) { $d.FriendlyName } else { 'USB Disk' }
            $style = if ($d.PartitionStyle) { $d.PartitionStyle } else { 'Desconocido' }
            $item = "Disco $($d.Number): $name - $sizeText - $style"
            [void]$diskList.Items.Add($item)
            $script:diskMap += $d
        }

        if ($diskList.Items.Count -eq 0) {
            $diskInfo.Text = 'No se detectaron discos USB. Conecte un pendrive y presione Actualizar.'
        } else {
            $diskList.SelectedIndex = -1
            $diskInfo.Text = 'Seleccione un disco de la lista. Verifique modelo, tamano y numero de serie antes de continuar.'
        }
    } finally {
        $diskList.EndUpdate()
    }
    Write-Log "Discos USB detectados: $($diskList.Items.Count)"
}

function Get-SelectedDisk {
    $idx = $diskList.SelectedIndex
    if ($idx -lt 0 -or $idx -ge $script:diskMap.Count) { return $null }
    return $script:diskMap[$idx]
}

function Update-SizeOptions {
    $d = Get-SelectedDisk
    if (-not $d) {
        $sizeHint.Text = 'Seleccione un disco.'
        $secondPartBox.Enabled = $false
        $secondPartBox.Checked = $false
        return
    }

    $diskMB = [int][math]::Floor(([uint64]$d.Size) / 1MB)
    if ($useAllRadio.Checked) {
        $sizeHint.Text = 'Se usara todo el disco. La PS3 solo leera la primera particion.'
        $secondPartBox.Enabled = $false
        $secondPartBox.Checked = $false
    } else {
        $partMB = [int]$sizeBox.Value * 1024
        $remainingMB = $diskMB - $partMB - 1
        if ($remainingMB -ge 1024) {
            $secondPartBox.Enabled = $true
            $sizeHint.Text = "GB. Quedaran aproximadamente $([math]::Floor($remainingMB / 1024)) GB sin usar."
        } else {
            $secondPartBox.Enabled = $false
            $secondPartBox.Checked = $false
            $sizeHint.Text = 'GB. No queda espacio suficiente para una segunda particion.'
        }
    }
}

function Update-DiskInfo {
    $d = Get-SelectedDisk
    if (-not $d) {
        $diskInfo.Text = 'Seleccione un disco USB.'
        Update-SizeOptions
        return
    }

    $sizeGB = [math]::Round(([uint64]$d.Size / 1GB), 2)
    $flags = New-Object System.Collections.Generic.List[string]
    if ($d.IsSystem -or $d.IsBoot) { $flags.Add('SISTEMA/ARRANQUE - NO PERMITIDO') }
    if ($d.IsReadOnly) { $flags.Add('SOLO LECTURA') }
    if ($d.LogicalSectorSize -gt 512) { $flags.Add('SECTOR LOGICO 4K - PUEDE NO SER COMPATIBLE') }

    $flagText = if ($flags.Count -gt 0) { ' | ' + ($flags -join ' | ') } else { '' }
    $serial = if ($d.SerialNumber) { $d.SerialNumber } else { 'no disponible' }

    $styleText = [string]$d.PartitionStyle
    if ($styleText -eq 'GPT') {
        $styleText = 'GPT (se convertira a MBR al formatear)'
    } elseif ($styleText -eq 'MBR') {
        $styleText = 'MBR (compatible, se reconstruira)'
    } elseif (-not $styleText) {
        $styleText = 'Desconocido (se convertira a MBR)'
    }

    $diskInfo.Text = "Disco $($d.Number): $($d.FriendlyName)`r`n" +
        "Tamano: $(Format-Bytes ([uint64]$d.Size)) ($sizeGB GB) | Estilo: $styleText | Bus: $($d.BusType) | Estado: $($d.OperationalStatus)`r`n" +
        "Sectores: logico $($d.LogicalSectorSize) / fisico $($d.PhysicalSectorSize) bytes | Serie: $serial$flagText"

    $maxGB = [int][math]::Floor($sizeGB)
    if ($maxGB -lt 1) { $maxGB = 1 }
    if ($maxGB -gt 2000) { $maxGB = 2000 }
    $sizeBox.Maximum = [decimal]$maxGB
    if ($sizeBox.Value -gt $sizeBox.Maximum) { $sizeBox.Value = $sizeBox.Maximum }
    Update-SizeOptions
}

function Validate-Inputs {
    $d = Get-SelectedDisk
    if (-not $d) { throw 'Seleccione un pendrive o disco USB.' }
    if (-not $d.IsUsb) { throw 'El disco seleccionado no parece ser USB. Operacion cancelada por seguridad.' }
    if ($d.IsSystem -or $d.IsBoot) { throw 'El disco seleccionado es de sistema o arranque. No se permite formatearlo.' }
    if (-not $confirmBox.Checked) { throw 'Debe marcar la casilla de confirmacion antes de continuar.' }

    $label = $labelBox.Text.Trim().ToUpperInvariant()
    $label = $label -replace '[^A-Z0-9_-]', ''
    if ($label -eq '') { $label = 'PS3USB' }
    if ($label.Length -gt 11) { $label = $label.Substring(0, 11) }

    $diskBytes = [uint64]$d.Size
    $diskMB = [int][math]::Floor($diskBytes / 1MB)
    if ($diskMB -lt 1024) { throw 'El disco es demasiado pequeno (menos de 1 GB).' }

    if ($useAllRadio.Checked) {
        if (($diskBytes / 1GB) -gt 2000) {
            throw 'MBR/FAT32 no permite usar todo el espacio de un disco mayor a 2 TB. Seleccione "Usar solo una parte" y elija 2000 GB o menos.'
        }
        $useAll = $true
        $partMB = $diskMB - 1
        $partGB = [math]::Round($diskBytes / 1GB, 2)
    } else {
        $partGB = [double]$sizeBox.Value
        $partMB = [int]$sizeBox.Value * 1024
        $useAll = $false
        if ($partMB -ge ($diskMB - 2)) {
            $useAll = $true
            $partMB = $diskMB - 1
        }
    }

    if ($partMB -lt 1024) { throw 'La particion debe tener al menos 1 GB.' }

    $remainingMB = $diskMB - $partMB - 1
    $secondPartition = $secondPartBox.Checked -and (-not $useAll) -and ($remainingMB -ge 1024)

    $partBytes = if ($useAll) { [uint64]($diskBytes - 1MB) } else { [uint64]($partMB * 1MB) }
    $recommended = Get-RecommendedAllocationUnit $partBytes

    $allocBytes = $recommended.Bytes
    $allocLabel = $recommended.Label
    if ($allocCombo.SelectedIndex -eq 1) {
        $allocBytes = 32768
        $allocLabel = '32 KB'
    } elseif ($allocCombo.SelectedIndex -eq 2) {
        $allocBytes = 65536
        $allocLabel = '64 KB'
    }

    $clusterCount = [math]::Ceiling([double]$partBytes / $allocBytes)
    $warning = $recommended.Warning

    if ($clusterCount -gt $script:Fat32MaxClusters) {
        if ($allocBytes -eq 32768) {
            throw 'Con 32 KB esta particion supera el limite de clusters de FAT32. Use 64 KB o reduzca el tamano de la particion.'
        }
        $warning = 'La particion supera el limite clasico de clusters FAT32 incluso con 64 KB. Windows 11 24H2 o superior puede permitirlo; si falla, reduzca la particion o use GUIFormat.'
    }

    if ($d.LogicalSectorSize -gt 512) {
        $sectorWarning = 'El disco reporta sectores logicos de 4 KB. La PS3 puede no reconocerlo. Si falla, pruebe con otro pendrive de sectores de 512 bytes.'
        if ($warning) { $warning = $warning + ' ' + $sectorWarning } else { $warning = $sectorWarning }
    }

    if ($secondPartition) {
        $secondText = "Se creara una segunda particion exFAT de aproximadamente $([math]::Floor($remainingMB / 1024)) GB. La PS3 solo leera la primera; algunos modelos pueden confundirse con dos particiones. Si no la reconoce, vuelva a formatear sin la segunda particion."
        if ($warning) { $warning = $warning + ' ' + $secondText } else { $warning = $secondText }
    }

    return [PSCustomObject]@{
        Disk            = $d
        DiskNumber      = [int]$d.Number
        UseAll          = $useAll
        PartMB          = $partMB
        PartGB          = $partGB
        PartBytes       = $partBytes
        Label           = $label
        AllocBytes      = $allocBytes
        AllocLabel      = $allocLabel
        ClusterCount    = [uint64]$clusterCount
        SecondPartition = [bool]$secondPartition
        SecondLabel     = 'PS3DATA'
        CreateFolders   = [bool]$createFoldersBox.Checked
        CreateReadme    = [bool]$createReadmeBox.Checked
        OpenAfter       = [bool]$openAfterBox.Checked
        Warning         = $warning
    }
}

function New-Ps3Structure {
    param(
        [string]$Root,
        [string]$Label,
        [string]$AllocLabel,
        [bool]$CreateFolders,
        [bool]$CreateReadme
    )

    if ($CreateFolders) {
        $folders = @(
            'PS3',
            'PS3\UPDATE',
            'PS3\SAVEDATA',
            'PS3\THEME',
            'PS3\EXPORT',
            'PS3ISO',
            'GAMES',
            'PKG',
            'packages',
            'exdata',
            'music',
            'video',
            'photo'
        )

        foreach ($folder in $folders) {
            $path = Join-Path $Root $folder
            if (-not (Test-Path -LiteralPath $path)) {
                $null = New-Item -ItemType Directory -Path $path -Force -ErrorAction Stop
            }
        }
        Write-Log "Carpetas PS3 creadas en $Root"
    }

    if ($CreateReadme) {
        $template = @'
PS3 USB - GUIA RAPIDA
=====================

Esta unidad fue preparada para PlayStation 3 con:
- Tabla de particiones: MBR
- Sistema de archivos: FAT32
- Etiqueta: {0}
- Tamano de asignacion: {1}
- Particion primaria (la PS3 solo lee la primera particion)

CARPETAS
--------
PS3\UPDATE      Coloque aqui PS3UPDAT.PUP para actualizar el sistema.
PS3\SAVEDATA    Copias de seguridad de partidas.
PS3\THEME       Temas.
PS3ISO          Juegos en formato ISO (webMAN/MultiMAN).
GAMES           Juegos en formato carpeta.
PKG             Paquetes .pkg para MultiMAN.
packages        Carpeta alternativa para gestores de paquetes.
exdata          Archivos .rap.
music/video/photo  Contenido multimedia.

IMPORTANTE: PKG MAYORES DE 4 GB
-------------------------------
FAT32 no permite archivos individuales de mas de 4 GB. Si su PKG pesa mas:
1. Abra este programa y use "Dividir PKG > 4 GB".
2. Copie TODAS las partes .66600, .66601, ... a la RAIZ del USB.
3. En la PS3, con MultiMAN, copie la primera parte a dev_hdd0/packages.
   MultiMAN unira las partes automaticamente.
Alternativa: instalar por FTP o desde una unidad NTFS/exFAT con prepISO/webMAN.

NOTA SOBRE LA CARPETA DEL PKG
-----------------------------
Para instalar desde el menu oficial de la PS3 (Package Manager), el archivo
.pkg debe estar en la RAIZ del USB, no dentro de una carpeta. La carpeta PKG
es util para MultiMAN y otros gestores.

IMPORTANTE: firmware oficial y CFW/HEN
--------------------------------------
Una PS3 con firmware oficial no instala archivos .pkg desde un USB.
Para ver "Install Package Files" o usar MultiMAN/webMAN necesita CFW
(custom firmware) o HEN instalado. Este programa solo prepara el
almacenamiento; no modifica la consola.

SI LA PS3 NO RECONOCE LA UNIDAD
-------------------------------
- Use un puerto USB 2.0 de la PS3, sin hubs.
- Pruebe otro cable y otro pendrive.
- Algunos pendrives USB 3.0 rapidos no son compatibles con PS3.
- La PS3 prefiere discos con sectores logicos de 512 bytes.
- La PS3 solo lee la primera particion.
- Verifique que la unidad no este protegida contra escritura.
- Si el pendrive es falsificado, su capacidad real puede ser menor.

Consejo: no desconecte la unidad mientras la PS3 este leyendo o escribiendo.

-----------------------------------------
Creado con PS3 USB Formatter v0.1
By HydraBoss9889
'@
        $text = $template -f $Label, $AllocLabel
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        [System.IO.File]::WriteAllText((Join-Path $Root 'LEEME_PS3.txt'), $text, $utf8Bom)
        Write-Log 'LEEME_PS3.txt creado.'
    }
}

function Format-ForPs3 {
    param($Plan)

    $disk = $Plan.Disk
    $diskNumber = $Plan.DiskNumber

    Write-Log '=== Iniciando formateo para PS3 ==='
    Write-Log "Disco: $diskNumber - $($disk.FriendlyName)"
    Write-Log "Tamano del disco: $(Format-Bytes ([uint64]$disk.Size))"
    Write-Log "Particion objetivo: $($Plan.PartGB) GB"
    Write-Log "Etiqueta: $($Plan.Label)"
    Write-Log "Asignacion: $($Plan.AllocLabel) ($($Plan.AllocBytes) bytes)"
    Write-Log "Clusters estimados: $($Plan.ClusterCount)"
    Write-Log "Segunda particion exFAT: $($Plan.SecondPartition)"
    if ($Plan.Warning) { Write-Log "ADVERTENCIA: $($Plan.Warning)" }

    $originalStyleText = if ($disk.PartitionStyle) { [string]$disk.PartitionStyle } else { 'Desconocido' }
    $msg = "Se va a BORRAR COMPLETAMENTE el Disco ${diskNumber}:`r`n`r`n" +
        "$($disk.FriendlyName)`r`n" +
        "Tamano: $(Format-Bytes ([uint64]$disk.Size))`r`n" +
        "Serie: $($disk.SerialNumber)`r`n" +
        "Estilo actual: $originalStyleText  ->  MBR`r`n`r`n" +
        "Se borraran todas las particiones y datos, se convertira la tabla a MBR " +
        "(la PS3 no lee GPT) y se creara una particion primaria FAT32 de $($Plan.PartGB) GB " +
        "con asignacion $($Plan.AllocLabel).`r`n`r`n" +
        '¿Desea continuar?'
    $res = [System.Windows.Forms.MessageBox]::Show(
        $msg, 'Confirmar formateo',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Warning,
        [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
    if ($res -ne 'Yes') {
        Write-Log 'Operacion cancelada por el usuario.'
        Set-Progress 0 'Operacion cancelada.'
        return
    }

    $completed = $false
    Set-Progress 3 'Preparando el formateo...'
    $script:busy = $true
    $diskGroup.Enabled = $false
    $optGroup.Enabled = $false
    $actionGroup.Enabled = $false
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        Set-Progress 8 'Desmontando la unidad...'
        try {
            $null = Set-Disk -Number $diskNumber -IsOffline $false -ErrorAction SilentlyContinue
            $null = Set-Disk -Number $diskNumber -IsReadOnly $false -ErrorAction SilentlyContinue
        } catch { }

        # Desmontar volumenes existentes para que DiskPart pueda limpiar el disco.
        try {
            $existing = Get-Partition -DiskNumber $diskNumber -ErrorAction SilentlyContinue |
                Where-Object { $_.DriveLetter }
            foreach ($p in $existing) {
                try { Dismount-Volume -DriveLetter $p.DriveLetter -Force -ErrorAction SilentlyContinue } catch { }
            }
        } catch { }

        $originalStyle = if ($disk.PartitionStyle) { [string]$disk.PartitionStyle } else { 'Desconocido' }
        Write-Log "Estilo de particiones original: $originalStyle"
        if ($originalStyle -ne 'MBR') {
            Write-Log "El disco esta en $originalStyle. Se convertira a MBR (la PS3 no lee GPT)."
        } else {
            Write-Log 'El disco ya esta en MBR; se reconstruira igualmente la tabla de particiones.'
        }

        # Paso 1: dejar el disco vacio y en MBR antes de crear la particion.
        Set-ProgressBusy 'Limpiando el disco y convirtiendo a MBR...'
        $prepared = $false
        try {
            $null = Invoke-DiskpartScript (Build-PrepareMbrScript -DiskNumber $diskNumber)
            $prepared = $true
            Start-Sleep -Seconds 1
            try {
                $preparedDisk = Get-Disk -Number $diskNumber -ErrorAction Stop
                Write-Log "Estilo tras la conversion: $($preparedDisk.PartitionStyle)"
            } catch { }
            Set-Progress 40 'Disco en MBR. Creando la particion primaria FAT32...'
        } catch {
            Write-Log "ADVERTENCIA: no se pudo preparar el disco por separado: $($_.Exception.Message)"
            Write-Log 'Se reintentara la conversion dentro del paso principal.'
            Set-Progress 30 'Reintentando la conversion a MBR en el paso principal...'
        }

        # Paso 2: crear la particion primaria FAT32 y asignarla.
        $mainScript = Build-DiskpartScript $Plan -SkipPrepare:$prepared
        Set-ProgressBusy 'Formateando en FAT32. Puede tardar unos minutos...'
        $diskpartError = $null
        try {
            $null = Invoke-DiskpartScript $mainScript
        } catch {
            $diskpartError = $_
            Write-Log "DiskPart fallo: $($_.Exception.Message)"
            Write-Log 'Se intentara un formateo alternativo con format.com...'

            Start-Sleep -Seconds 1
            $afterFail = $null
            try { $afterFail = Get-Disk -Number $diskNumber -ErrorAction Stop } catch { }
            $partFail = Get-Partition -DiskNumber $diskNumber -PartitionNumber 1 -ErrorAction SilentlyContinue

            if (-not $afterFail -or $afterFail.PartitionStyle -ne 'MBR' -or -not $partFail) {
                throw $diskpartError
            }

            $letterFail = Ensure-DriveLetter -DiskNumber $diskNumber -PartitionNumber 1
            if (-not $letterFail) { throw $diskpartError }

            $allocArg = if ($Plan.AllocBytes -eq 32768) { '32K' } else { '64K' }
            $formatCommand = 'echo Y| format.com {0}: /FS:FAT32 /A:{1} /Q /V:{2} /Y' -f $letterFail, $allocArg, $Plan.Label
            $formatOut = cmd.exe /c $formatCommand 2>&1 | Out-String
            $formatExit = $LASTEXITCODE
            if ($formatOut.Trim().Length -gt 0) { Write-Log $formatOut.Trim() }
            if ($formatExit -ne 0) {
                throw "El formateo alternativo tambien fallo (codigo $formatExit). Error original: $($diskpartError.Exception.Message)"
            }
            Write-Log 'Formateo alternativo completado.'
        }

        Set-Progress 65 'Verificando el volumen creado...'
        Start-Sleep -Seconds 2
        try { Update-HostStorageCache -ErrorAction SilentlyContinue } catch { }

        $after = Get-Disk -Number $diskNumber -ErrorAction Stop
        Write-Log "Estilo de disco resultante: $($after.PartitionStyle)"
        if ($after.PartitionStyle -ne 'MBR') {
            throw "El disco no quedo en MBR (detectado: $($after.PartitionStyle)). La PS3 no lo reconoceria. Revise el registro."
        }

        $vol = Get-PartitionVolume -DiskNumber $diskNumber -PartitionNumber 1
        if (-not $vol) { throw 'No se pudo encontrar el volumen FAT32 creado.' }
        if ($vol.FileSystem -ne 'FAT32') {
            throw "El volumen creado no quedo en FAT32 (detectado: $($vol.FileSystem))."
        }

        Write-Log "Volumen principal: $($vol.DriveLetter): | FS: $($vol.FileSystem) | Etiqueta: $($vol.FileSystemLabel) | Tamano: $(Format-Bytes ([uint64]$vol.Size))"

        try {
            $partInfo = Get-Partition -DiskNumber $diskNumber -PartitionNumber 1 -ErrorAction Stop
            $aligned = [bool](($partInfo.Offset % 1MB) -eq 0)
            Write-Log "Primera particion: posicion $($partInfo.Offset) bytes | alineada a 1 MB: $aligned"
        } catch { }

        Set-Progress 72 'Comprobando FAT32, asignacion y escritura/lectura...'
        $check = Test-FormattedVolume -DriveLetter $vol.DriveLetter -ExpectedAllocBytes $Plan.AllocBytes
        $realClusterKB = if ($check.ClusterBytes -gt 0) { [math]::Round($check.ClusterBytes / 1024) } else { 0 }
        $writeText = if ($check.CanWrite) { 'OK' } else { 'FALLO' }
        Write-Log "Verificacion: cluster real $realClusterKB KB | escritura/lectura: $writeText"
        foreach ($checkWarning in $check.Warnings) {
            Write-Log "ADVERTENCIA: $checkWarning"
        }

        $root = "$($vol.DriveLetter):\"
        if ($Plan.CreateFolders -or $Plan.CreateReadme) {
            Set-Progress 84 'Creando carpetas y archivo LEEME_PS3.txt...'
            try {
                New-Ps3Structure -Root $root -Label $Plan.Label -AllocLabel $Plan.AllocLabel `
                    -CreateFolders $Plan.CreateFolders -CreateReadme $Plan.CreateReadme
            } catch {
                Write-Log "ADVERTENCIA: el formato se completo, pero no se pudieron crear las carpetas/LEEME: $($_.Exception.Message)"
            }
        }

        if ($Plan.SecondPartition) {
            try {
                Set-ProgressBusy 'Creando la segunda particion exFAT para la PC...'
                Write-Log 'Creando segunda particion exFAT para PC...'
                $secondScript = Build-SecondPartitionScript $Plan
                $null = Invoke-DiskpartScript $secondScript
                Start-Sleep -Seconds 1
                try { Update-HostStorageCache -ErrorAction SilentlyContinue } catch { }
                $vol2 = Get-PartitionVolume -DiskNumber $diskNumber -PartitionNumber 2
                if ($vol2) {
                    Write-Log "Volumen secundario: $($vol2.DriveLetter): | FS: $($vol2.FileSystem) | Etiqueta: $($vol2.FileSystemLabel) | Tamano: $(Format-Bytes ([uint64]$vol2.Size))"
                } else {
                    Write-Log 'ADVERTENCIA: la segunda particion se creo, pero Windows no le asigno una letra. Puede asignarla desde Administracion de discos.'
                }
            } catch {
                Write-Log "ADVERTENCIA: no se pudo crear la segunda particion: $($_.Exception.Message)"
                Write-Log 'La primera particion FAT32 para PS3 sigue funcionando.'
            }
        }

        $okMsg = "Formateo completado.`r`n`r`n" +
            "Disco $diskNumber preparado para PS3.`r`n" +
            "Sistema: FAT32`r`n" +
            "Particion: $($Plan.PartGB) GB`r`n" +
            "Asignacion: $($Plan.AllocLabel)" + $(if ($realClusterKB -gt 0) { " (real: $realClusterKB KB)" } else { '' }) + "`r`n" +
            "Etiqueta: $($Plan.Label)`r`n" +
            "Unidad: $($vol.DriveLetter):`r`n" +
            "Prueba de escritura/lectura: $writeText"
        if ($Plan.Warning) { $okMsg += "`r`n`r`nAdvertencia: $($Plan.Warning)" }
        foreach ($checkWarning in $check.Warnings) { $okMsg += "`r`n`r`nAviso: $checkWarning" }
        $okMsg += "`r`n`r`nRecuerde: la PS3 solo lee la primera particion y no admite archivos de mas de 4 GB."
        $completed = $true
        Set-Progress 100 'Formateo completado correctamente.'
        [System.Windows.Forms.MessageBox]::Show($okMsg, 'PS3 USB Formatter', 'OK', 'Information') | Out-Null
        Write-Log '=== Formateo completado con exito ==='

        if ($Plan.OpenAfter) {
            try { Start-Process explorer.exe -ArgumentList $root } catch { }
        }
    } catch {
        Write-Log "ERROR: $($_.Exception.Message)"
        Set-Progress 0 'Error durante el formateo. Revise el registro.'
        [System.Windows.Forms.MessageBox]::Show(
            "Ocurrio un error durante el formateo:`r`n`r`n$($_.Exception.Message)`r`n`r`n" +
            'Revise el registro. Asegurese de que el pendrive no este en uso, no tenga proteccion contra escritura y que no sea un disco de sistema.',
            'Error', 'OK', 'Error') | Out-Null
    } finally {
        $script:busy = $false
        $diskGroup.Enabled = $true
        $optGroup.Enabled = $true
        $actionGroup.Enabled = $true
        $confirmBox.Checked = $false
        $formatBtn.Enabled = $true
        $refreshBtn.Enabled = $true
        $splitBtn.Enabled = $true
        $form.Cursor = [System.Windows.Forms.Cursors]::Default
        Refresh-DiskList
        Update-DiskInfo
        if ($completed) {
            Set-Progress 100 'Listo. Disco preparado para PS3.'
        } else {
            Reset-Progress 'Operacion no completada. Revise el registro.'
        }
    }
}

function Split-LargeFile {
    $openDialog = New-Object System.Windows.Forms.OpenFileDialog
    $openDialog.Title = 'Seleccione el archivo PKG o ISO mayor de 4 GB'
    $openDialog.Filter = 'Archivos PKG/ISO (*.pkg;*.iso)|*.pkg;*.iso|Todos los archivos (*.*)|*.*'
    if ($openDialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }

    $source = $openDialog.FileName
    $file = Get-Item -LiteralPath $source -ErrorAction Stop
    if ($file.Length -le 4294967295) {
        [System.Windows.Forms.MessageBox]::Show(
            "El archivo no supera los 4 GB y no necesita dividirse.`r`n`r`n$($file.Name)",
            'Sin cambios', 'OK', 'Information') | Out-Null
        return
    }

    $folderDialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderDialog.Description = 'Seleccione la carpeta de destino (por ejemplo, la carpeta PKG del USB FAT32)'
    if ($folderDialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $outDir = $folderDialog.SelectedPath

    $baseName = $file.Name
    $partCount = [int][math]::Ceiling([double]$file.Length / $script:ChunkSize)

    for ($i = 0; $i -lt $partCount; $i++) {
        $target = Join-Path $outDir ($baseName + '.6660' + $i)
        if (Test-Path -LiteralPath $target) {
            throw "Ya existe una parte con el nombre $target. Borrela o elija otra carpeta."
        }
    }

    $drive = $null
    try {
        $rootPath = [System.IO.Path]::GetPathRoot($outDir)
        $drive = New-Object System.IO.DriveInfo -ArgumentList $rootPath
    } catch {
        # Si no se puede consultar el espacio, se intenta igualmente.
    }
    if ($drive -and $drive.AvailableFreeSpace -lt ($file.Length + 20MB)) {
        throw 'No hay espacio libre suficiente en la carpeta de destino.'
    }

    $confirm = [System.Windows.Forms.MessageBox]::Show(
        "Se dividira:`r`n$($file.Name)`r`n($(Format-Bytes ([uint64]$file.Length)))`r`n`r`n" +
        "en $partCount partes de hasta 4 GB.`r`n`r`n" +
        "Las partes se llamaran $baseName.66600, .66601, etc.`r`n" +
        'MultiMAN puede unirlas en la PS3. ¿Continuar?',
        'Dividir archivo', 'YesNo', 'Question')
    if ($confirm -ne 'Yes') { return }

    $script:busy = $true
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $form.Enabled = $false
    $progress = New-Object System.Windows.Forms.Form
    $progress.Text = 'Dividiendo archivo...'
    $progress.Size = New-Object System.Drawing.Size(520, 150)
    $progress.StartPosition = 'CenterParent'
    $progress.FormBorderStyle = 'FixedDialog'
    $progress.MaximizeBox = $false
    $progress.MinimizeBox = $false
    $progress.ControlBox = $false
    $progress.TopMost = $true

    $progressLabel = New-Object System.Windows.Forms.Label
    $progressLabel.Text = 'Preparando...'
    $progressLabel.Location = New-Object System.Drawing.Point(15, 15)
    $progressLabel.Size = New-Object System.Drawing.Size(475, 25)
    $progress.Controls.Add($progressLabel)

    $progressBar = New-Object System.Windows.Forms.ProgressBar
    $progressBar.Location = New-Object System.Drawing.Point(15, 50)
    $progressBar.Size = New-Object System.Drawing.Size(475, 25)
    $progressBar.Minimum = 0
    $progressBar.Maximum = 100
    $progress.Controls.Add($progressBar)

    $progressNote = New-Object System.Windows.Forms.Label
    $progressNote.Text = 'No cierre esta ventana. Esto puede tardar varios minutos.'
    $progressNote.Location = New-Object System.Drawing.Point(15, 82)
    $progressNote.Size = New-Object System.Drawing.Size(475, 20)
    $progress.Controls.Add($progressNote)

    $progress.Show()
    [System.Windows.Forms.Application]::DoEvents()

    $bufferSize = 1048576
    $buffer = New-Object byte[] $bufferSize
    $inStream = $null
    $processed = [uint64]0
    $lastPercent = -1

    try {
        $inStream = [System.IO.File]::OpenRead($source)
        for ($i = 0; $i -lt $partCount; $i++) {
            $target = Join-Path $outDir ($baseName + '.6660' + $i)
            $outStream = [System.IO.File]::Create($target)
            try {
                $remaining = [long][math]::Min([long]$script:ChunkSize, [long]($file.Length - ([long]$i * [long]$script:ChunkSize)))
                while ($remaining -gt 0) {
                    $toRead = [int][math]::Min([long]$bufferSize, $remaining)
                    $read = $inStream.Read($buffer, 0, $toRead)
                    if ($read -le 0) { throw 'Fin de archivo inesperado durante la division.' }
                    $outStream.Write($buffer, 0, $read)
                    $remaining -= $read
                    $processed += [uint64]$read
                    $percent = [int](($processed / $file.Length) * 100)
                    if ($percent -ne $lastPercent) {
                        $progressBar.Value = [math]::Min(100, $percent)
                        $progressLabel.Text = "Parte $($i + 1) de $partCount - $percent% ($(Format-Bytes ([uint64]$processed)) de $(Format-Bytes ([uint64]$file.Length)))"
                        [System.Windows.Forms.Application]::DoEvents()
                        $lastPercent = $percent
                    }
                }
            } finally {
                $outStream.Close()
                $outStream.Dispose()
            }
        }

        $progressBar.Value = 100
        $progressLabel.Text = 'Completado.'
        [System.Windows.Forms.Application]::DoEvents()

        $splitTemplate = @'
ARCHIVO DIVIDIDO PARA PS3
=========================

Archivo original: {0}
Partes creadas: {1}
Carpeta: {2}

COMO USARLO EN LA PS3
---------------------
1. Copie TODAS las partes (.66600, .66601, ...) a la PS3.
2. Con MultiMAN, abra el administrador de archivos.
3. Copie la primera parte a dev_hdd0/packages.
4. MultiMAN unira automaticamente las partes en un solo archivo.
5. Instale el PKG resultante desde el menu de la PS3.

Tambien puede copiar las partes a un USB FAT32. Para que aparezcan en
el menu oficial de la PS3, dejelas en la RAIZ del USB. Para MultiMAN,
puede usar la carpeta PKG.

Nota: no cambie el nombre de las partes; MultiMAN las reconoce por la
terminacion .66600, .66601, etc.
'@
        $splitText = $splitTemplate -f $file.Name, $partCount, $outDir
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        [System.IO.File]::WriteAllText((Join-Path $outDir 'LEEME_SPLIT.txt'), $splitText, $utf8Bom)

        Write-Log "Archivo dividido en $partCount partes: $outDir"
        [System.Windows.Forms.MessageBox]::Show(
            "Division completada.`r`n`r`n$partCount partes creadas en:`r`n$outDir`r`n`r`n" +
            'Copie todas las partes a la PS3 y use MultiMAN para unirlas.',
            'Listo', 'OK', 'Information') | Out-Null
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            "Error al dividir el archivo:`r`n`r`n$($_.Exception.Message)",
            'Error', 'OK', 'Error') | Out-Null
    } finally {
        if ($inStream) { $inStream.Close(); $inStream.Dispose() }
        $progress.Close()
        $progress.Dispose()
        $script:busy = $false
        $form.Enabled = $true
        $form.Cursor = [System.Windows.Forms.Cursors]::Default
    }
}

function Show-DiskAnalysis {
    $d = Get-SelectedDisk
    if (-not $d) {
        [System.Windows.Forms.MessageBox]::Show('Seleccione un disco USB para analizar.', 'Analizar disco', 'OK', 'Information') | Out-Null
        return
    }

    $lines = New-Object System.Collections.Generic.List[string]
    $issues = New-Object System.Collections.Generic.List[string]

    $lines.Add("ANALISIS DEL DISCO $($d.Number)")
    $lines.Add("Modelo: $($d.FriendlyName)")
    $lines.Add("Tamano: $(Format-Bytes ([uint64]$d.Size))")
    $lines.Add("Estilo de particiones: $($d.PartitionStyle)")
    $lines.Add("Sectores: logico $($d.LogicalSectorSize) / fisico $($d.PhysicalSectorSize) bytes")
    $lines.Add("Serie: $($d.SerialNumber)")

    if ($d.PartitionStyle -ne 'MBR') {
        $issues.Add("La tabla de particiones es $($d.PartitionStyle), no MBR. La PS3 no la reconocera.")
    }
    if ($d.LogicalSectorSize -gt 512) {
        $issues.Add('El disco usa sectores logicos de 4 KB; puede no ser compatible con la PS3.')
    }

    $parts = @()
    try {
        $parts = @(Get-Partition -DiskNumber ([int]$d.Number) -ErrorAction Stop | Sort-Object PartitionNumber)
    } catch {
        $lines.Add('No se pudieron leer las particiones.')
    }

    if ($parts.Count -eq 0) {
        $issues.Add('El disco no tiene particiones.')
    } else {
        $lines.Add('')
        $lines.Add('Particiones:')
        foreach ($p in $parts) {
            $fs = ''
            $label = ''
            $cluster = ''
            $vol = $null
            try { $vol = Get-Volume -Partition $p -ErrorAction Stop | Select-Object -First 1 } catch { }
            if ($vol) {
                $fs = $vol.FileSystem
                $label = $vol.FileSystemLabel
                if ($p.DriveLetter) {
                    try {
                        $cimVol = Get-CimInstance Win32_Volume -Filter "DriveLetter='$($p.DriveLetter):'" -ErrorAction Stop | Select-Object -First 1
                        if ($cimVol -and $cimVol.BlockSize) { $cluster = $cimVol.BlockSize }
                    } catch { }
                }
            }
            $letter = if ($p.DriveLetter) { "$($p.DriveLetter):" } else { 'sin letra' }
            $clusterText = if ($cluster) { " | cluster $([math]::Round($cluster / 1024)) KB" } else { '' }
            $lines.Add("  $($p.PartitionNumber): $letter | $([math]::Round(([uint64]$p.Size) / 1GB, 2)) GB | FS: $fs | Etiqueta: $label$clusterText")
        }

        $first = $parts[0]
        $firstVol = $null
        try { $firstVol = Get-Volume -Partition $first -ErrorAction Stop | Select-Object -First 1 } catch { }

        if (-not $firstVol) {
            $issues.Add('La primera particion no tiene un volumen reconocible.')
        } else {
            if ($firstVol.FileSystem -ne 'FAT32') {
                $issues.Add("La primera particion usa $($firstVol.FileSystem), no FAT32.")
            }
            if ([uint64]$firstVol.Size -gt 2TB) {
                $issues.Add('La primera particion supera los 2 TB; la PS3 puede no reconocerla.')
            }

            if ($firstVol.DriveLetter) {
                try {
                    $analysisRoot = "$($firstVol.DriveLetter):\"
                    $rootPkgs = @(Get-ChildItem -LiteralPath $analysisRoot -Filter '*.pkg' -File -ErrorAction SilentlyContinue)
                    $rootParts = @(Get-ChildItem -LiteralPath $analysisRoot -Filter '*.666*' -File -ErrorAction SilentlyContinue)
                    $lines.Add('')
                    $lines.Add("Archivos PKG en la raiz: $($rootPkgs.Count)")
                    if ($rootParts.Count -gt 0) {
                        $lines.Add("Partes divididas en la raiz: $($rootParts.Count) (MultiMAN las une en la PS3)")
                    }
                    if ($rootPkgs.Count -eq 0 -and $rootParts.Count -eq 0) {
                        $lines.Add('No hay PKG en la raiz. El menu oficial de la PS3 no muestra PKG dentro de carpetas.')
                    }
                } catch { }
            }
        }

        if ($parts.Count -gt 1) {
            $issues.Add('Hay mas de una particion. La PS3 solo lee la primera; si no la reconoce, deje una sola.')
        }
    }

    $lines.Add('')
    if ($issues.Count -eq 0) {
        $lines.Add('RESULTADO: cumple los requisitos basicos para PS3.')
        $lines.Add('Recuerde que la compatibilidad final depende del modelo de pendrive y del puerto USB.')
    } else {
        $lines.Add('RESULTADO: posibles problemas:')
        foreach ($issue in $issues) { $lines.Add(" - $issue") }
        $lines.Add('')
        $lines.Add('Puede usar "Formatear para PS3" para corregir MBR, FAT32 y la primera particion.')
    }

    $text = $lines -join "`r`n"
    Write-Log $text
    [System.Windows.Forms.MessageBox]::Show($text, 'Analisis del disco', 'OK', 'Information') | Out-Null
}

function Show-Help {
    $text = @'
REQUISITOS DE LA PS3 PARA USB
=============================

- Tabla de particiones: MBR (no GPT).
- Sistema de archivos: FAT32 (no NTFS ni exFAT para el sistema oficial).
- La PS3 lee solamente la PRIMERA particion del disco.
- Tamano maximo practico: 2 TB por limitacion de MBR/FAT32.
- Tamano de asignacion recomendado: 32 KB. En particiones grandes se usa 64 KB.
- La PS3 prefiere discos con sectores logicos de 512 bytes.
- No use hubs USB; conecte el disco directamente a la PS3.
- Algunos pendrives USB 3.0 rapidos no son compatibles.

PKG MAYORES DE 4 GB
===================
FAT32 no permite archivos individuales de mas de 4 GB. Use el boton
"Dividir PKG > 4 GB" para crear partes .66600, .66601, etc. MultiMAN
las une al copiarlas al disco interno de la PS3. Tambien puede usar
FTP o una unidad NTFS/exFAT con prepISO/webMAN.

Para instalar desde el menu oficial de la PS3, el .pkg debe estar en
la RAIZ del USB. La carpeta PKG es para MultiMAN u otros gestores.

IMPORTANTE: una PS3 con firmware oficial no instala archivos .pkg
desde un USB. Necesita CFW (custom firmware) o HEN, y un gestor como
MultiMAN o webMAN. Este programa solo prepara el almacenamiento.

SI EL FORMATO FALLA
===================
- Cierre Explorador de Windows y programas que usen el pendrive.
- Desactive temporalmente el antivirus si bloquea DiskPart.
- Verifique que el pendrive no tenga proteccion contra escritura.
- Pruebe otro puerto USB y otro cable.
- Si el pendrive es de marca desconocida, verifique su capacidad real
  con h2testw; las unidades falsas suelen fallar al formatear.

ADVERTENCIA
===========
Este programa borra TODOS los datos del disco seleccionado. Verifique
dos veces el numero de disco, el modelo, el tamano y el numero de serie
antes de confirmar.
'@
    [System.Windows.Forms.MessageBox]::Show($text, 'Ayuda / requisitos PS3', 'OK', 'Information') | Out-Null
}

# ---------------------------------------------------------------------------
# Eventos
# ---------------------------------------------------------------------------

$refreshBtn.Add_Click({
    try {
        Refresh-DiskList
        Update-DiskInfo
    } catch {
        Write-Log "Error al actualizar: $($_.Exception.Message)"
    }
})

$diskList.Add_SelectedIndexChanged({ Update-DiskInfo })
$useAllRadio.Add_CheckedChanged({ Update-SizeOptions })
$useCustomRadio.Add_CheckedChanged({
    $sizeBox.Enabled = $useCustomRadio.Checked
    Update-SizeOptions
})
$sizeBox.Add_ValueChanged({ Update-SizeOptions })

$formatBtn.Add_Click({
    try {
        $plan = Validate-Inputs
        if ($plan.Warning) {
            $answer = [System.Windows.Forms.MessageBox]::Show(
                $plan.Warning + "`r`n`r`n¿Desea continuar de todos modos?",
                'Advertencia de compatibilidad',
                [System.Windows.Forms.MessageBoxButtons]::YesNo,
                [System.Windows.Forms.MessageBoxIcon]::Warning,
                [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
            if ($answer -ne 'Yes') {
                Write-Log 'Cancelado por advertencia de compatibilidad.'
                return
            }
        }
        Format-ForPs3 $plan
    } catch {
        Write-Log "Validacion: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Validacion', 'OK', 'Warning') | Out-Null
    }
})

$splitBtn.Add_Click({
    try { Split-LargeFile } catch {
        Write-Log "Error en divisor: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Error', 'OK', 'Error') | Out-Null
    }
})

$analyzeBtn.Add_Click({
    try { Show-DiskAnalysis } catch {
        Write-Log "Error al analizar: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Analizar disco', 'OK', 'Error') | Out-Null
    }
})

$helpBtn.Add_Click({ Show-Help })

$form.Add_FormClosing({
    param($sender, $eventArgs)
    if ($script:busy) {
        $eventArgs.Cancel = $true
        [System.Windows.Forms.MessageBox]::Show(
            'Hay una operacion en curso. Espere a que termine antes de cerrar.',
            'Operacion en curso', 'OK', 'Warning') | Out-Null
    }
})

# ---------------------------------------------------------------------------
# Inicio
# ---------------------------------------------------------------------------

Refresh-DiskList
Update-DiskInfo
Write-Log "PS3 USB Formatter v$($script:Version) - By HydraBoss9889 - iniciado como Administrador."
Write-Log 'Seleccione un disco USB, configure las opciones y presione "Formatear para PS3".'

if ($UiTest) {
    $form.CreateControl()
    Write-Host "UI_OK controles=$($form.Controls.Count)"

    if ($authorLabel.Text -ne 'By HydraBoss9889') {
        throw "UI test: falta la marca del autor (encontrado: '$($authorLabel.Text)')."
    }
    if ($form.Text -notlike '*By HydraBoss9889*') {
        throw 'UI test: el titulo de la ventana no incluye By HydraBoss9889.'
    }

    # Prueba de la logica de validacion con un disco simulado de 64 GB.
    $fake = [PSCustomObject]@{
        Number             = 99
        FriendlyName       = 'USB de prueba'
        Size               = [uint64]68719476736
        PartitionStyle     = 'GPT'
        BusType            = 'USB'
        IsSystem           = $false
        IsBoot             = $false
        IsReadOnly         = $false
        OperationalStatus  = 'Online'
        LogicalSectorSize  = 512
        PhysicalSectorSize = 512
        SerialNumber       = 'TEST123'
        Path               = '\\\\.\\PHYSICALDRIVE99'
        IsUsb              = $true
    }
    $script:diskMap = @($fake)
    $diskList.Items.Clear()
    [void]$diskList.Items.Add('Disco 99: USB de prueba')
    $diskList.SelectedIndex = 0
    $confirmBox.Checked = $true
    $useAllRadio.Checked = $true

    $planAll = Validate-Inputs
    if (-not $planAll.UseAll) { throw 'UI test: se esperaba UseAll.' }
    if ($planAll.AllocBytes -ne 32768) { throw 'UI test: se esperaba 32 KB para 64 GB.' }

    $useCustomRadio.Checked = $true
    $sizeBox.Value = 32
    $secondPartBox.Checked = $true
    $planCustom = Validate-Inputs
    if ($planCustom.UseAll) { throw 'UI test: se esperaba una particion personalizada.' }
    if (-not $planCustom.SecondPartition) { throw 'UI test: se esperaba segunda particion.' }
    if ($planCustom.PartMB -ne 32768) { throw 'UI test: se esperaba 32768 MB.' }

    $fake.Size = [uint64]137438953472
    $sizeBox.Maximum = 2000
    $sizeBox.Value = 128
    $secondPartBox.Checked = $false
    $plan128 = Validate-Inputs
    if ($plan128.AllocBytes -ne 65536) { throw 'UI test: se esperaba 64 KB para 128 GB.' }

    $fake.Size = [uint64]4398046511104
    $useAllRadio.Checked = $true
    $blocked = $false
    try { $null = Validate-Inputs } catch { $blocked = $true }
    if (-not $blocked) { throw 'UI test: se esperaba bloqueo para disco > 2 TB con UseAll.' }

    if ($script:Version -ne '0.1') { throw "UI test: se esperaba version 0.1, obtenido $($script:Version)." }
    if (-not $script:progressBar) { throw 'UI test: no se creo la barra de progreso.' }
    Set-Progress 50 'Prueba de progreso'
    if ($script:progressBar.Value -ne 50) { throw 'UI test: la barra de progreso no acepto el valor 50.' }
    Reset-Progress 'Listo.'
    if ($script:progressBar.Value -ne 0) { throw 'UI test: la barra de progreso no se reinicio.' }

    $client = $form.ClientSize
    foreach ($control in $form.Controls) {
        $right = $control.Location.X + $control.Width
        $bottom = $control.Location.Y + $control.Height
        if ($right -gt $client.Width + 1 -or $bottom -gt $client.Height + 1) {
            throw "UI test: el control '$($control.Name)' se sale de la ventana (derecha $right, abajo $bottom, cliente $($client.Width)x$($client.Height))."
        }
    }

    Write-Host 'UI_PLAN_TEST_OK'

    if ($env:PS3_UI_SCREENSHOT) {
        try {
            $form.Show()
            [System.Windows.Forms.Application]::DoEvents()
            $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
            $g.Dispose()
            $bmp.Save($env:PS3_UI_SCREENSHOT, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $form.Hide()
            Write-Host "UI_SCREENSHOT_OK $($env:PS3_UI_SCREENSHOT)"
        } catch {
            Write-Host "UI_SCREENSHOT_FAIL $($_.Exception.Message)"
        }
    }

    $form.Dispose()
    exit 0
}

[void]$form.ShowDialog()
