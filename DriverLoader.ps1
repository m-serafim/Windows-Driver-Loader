#Requires -RunAsAdministrator
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ── State ───────────────────────────────────────────────
$script:DriverPath   = $null
$script:ServiceName  = $null
$script:LastError    = $null

$script:TransientMode         = $false
$script:DeleteSysFile         = $false
$script:TransientDriverLoaded = $false
$script:TransientBinaryPath   = $null

# ── Colors ──────────────────────────────────────────────
$BG        = [System.Drawing.Color]::FromArgb(10, 10, 10)
$CardBG    = [System.Drawing.Color]::FromArgb(17, 17, 17)
$BorderBtn = [System.Drawing.Color]::FromArgb(37, 37, 37)
$White     = [System.Drawing.Color]::FromArgb(232, 232, 232)
$Gray      = [System.Drawing.Color]::FromArgb(136, 136, 136)
$Green     = [System.Drawing.Color]::FromArgb(34, 197, 94)
$Red       = [System.Drawing.Color]::FromArgb(239, 68, 68)
$Amber     = [System.Drawing.Color]::FromArgb(245, 158, 11)

$SmallFont  = New-Object System.Drawing.Font("Segoe UI", 9)
$BtnFont    = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$TitleFont  = New-Object System.Drawing.Font("Segoe UI", 18, [System.Drawing.FontStyle]::Bold)
$SubFont    = New-Object System.Drawing.Font("Segoe UI", 9)
$FileFont   = New-Object System.Drawing.Font("Consolas", 10)
$MsgFont    = New-Object System.Drawing.Font("Segoe UI", 10)
$DetailFont = New-Object System.Drawing.Font("Consolas", 8.5)

# ── Dimensions (all [int] to avoid ps2exe op_Subtraction) ──
[int]$formW   = 480
[int]$formH   = 520
[int]$pad      = 32
[int]$innerW   = $formW - ($pad * 2)

# ── Window ──────────────────────────────────────────────
$form = New-Object System.Windows.Forms.Form
$form.Text            = "Driver Loader"
$form.ClientSize      = New-Object System.Drawing.Size($formW, $formH)
$form.StartPosition   = "CenterScreen"
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox     = $false
$form.BackColor       = $BG
$form.ForeColor       = $White
$form.Font            = $SmallFont

# ── Helper: native SCM API wrapper (no sc.exe) ────────
if (-not ("NativeServiceApi" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class NativeServiceApi
{
    [StructLayout(LayoutKind.Sequential)]
    public struct SERVICE_STATUS
    {
        public int dwServiceType;
        public int dwCurrentState;
        public int dwControlsAccepted;
        public int dwWin32ExitCode;
        public int dwServiceSpecificExitCode;
        public int dwCheckPoint;
        public int dwWaitHint;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct SERVICE_STATUS_PROCESS
    {
        public int dwServiceType;
        public int dwCurrentState;
        public int dwControlsAccepted;
        public int dwWin32ExitCode;
        public int dwServiceSpecificExitCode;
        public int dwCheckPoint;
        public int dwWaitHint;
        public int dwProcessId;
        public int dwServiceFlags;
    }

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern IntPtr OpenSCManager(string machineName, string databaseName, int desiredAccess);

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern IntPtr OpenService(IntPtr hSCManager, string lpServiceName, int desiredAccess);

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern IntPtr CreateService(
        IntPtr hSCManager,
        string lpServiceName,
        string lpDisplayName,
        int dwDesiredAccess,
        int dwServiceType,
        int dwStartType,
        int dwErrorControl,
        string lpBinaryPathName,
        string lpLoadOrderGroup,
        IntPtr lpdwTagId,
        string lpDependencies,
        string lpServiceStartName,
        string lpPassword);

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool ChangeServiceConfig(
        IntPtr hService,
        int dwServiceType,
        int dwStartType,
        int dwErrorControl,
        string lpBinaryPathName,
        string lpLoadOrderGroup,
        IntPtr lpdwTagId,
        string lpDependencies,
        string lpServiceStartName,
        string lpPassword,
        string lpDisplayName);

    [DllImport("advapi32.dll", SetLastError = true)]
    public static extern bool StartService(IntPtr hService, int dwNumServiceArgs, string[] lpServiceArgVectors);

    [DllImport("advapi32.dll", SetLastError = true)]
    public static extern bool ControlService(IntPtr hService, int dwControl, ref SERVICE_STATUS lpServiceStatus);

    [DllImport("advapi32.dll", SetLastError = true)]
    public static extern bool DeleteService(IntPtr hService);

    [DllImport("advapi32.dll", SetLastError = true)]
    public static extern bool QueryServiceStatusEx(
        IntPtr hService,
        int infoLevel,
        IntPtr lpBuffer,
        int cbBufSize,
        ref int pcbBytesNeeded);

    [DllImport("advapi32.dll", SetLastError = true)]
    public static extern bool CloseServiceHandle(IntPtr hSCObject);
}
"@
}

if (-not ("NativeNtApi" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class NativeNtApi
{
    [StructLayout(LayoutKind.Sequential)]
    public struct UNICODE_STRING
    {
        public ushort Length;
        public ushort MaximumLength;
        public IntPtr Buffer;
    }

    [DllImport("ntdll.dll")]
    public static extern void RtlInitUnicodeString(
        ref UNICODE_STRING DestinationString,
        [MarshalAs(UnmanagedType.LPWStr)] string SourceString);

    [DllImport("ntdll.dll")]
    public static extern int NtUnloadDriver(ref UNICODE_STRING DriverServiceName);
}
"@
}

$SC_MANAGER_ALL_ACCESS = 0xF003F
$SERVICE_ALL_ACCESS    = 0xF01FF
$SERVICE_QUERY_STATUS  = 0x0004
$SERVICE_START         = 0x0010
$SERVICE_STOP          = 0x0020
$SERVICE_CHANGE_CONFIG = 0x0002
$DELETE_ACCESS         = 0x00010000

$SERVICE_KERNEL_DRIVER = 0x00000001
$SERVICE_DEMAND_START  = 0x00000003
$SERVICE_ERROR_NORMAL  = 0x00000001
$SERVICE_CONTROL_STOP  = 0x00000001

$SC_STATUS_PROCESS_INFO = 0
$SERVICE_STOPPED        = 1
$SERVICE_RUNNING        = 4

function Get-Win32Message {
    param([int]$Code)
    return (New-Object System.ComponentModel.Win32Exception($Code)).Message
}

function New-Win32Failure {
    param([string]$Context, [int]$Code)
    $ex = New-Object System.Exception("$Context (code $Code): $(Get-Win32Message -Code $Code)")
    $ex.Data["Win32Code"] = $Code
    return $ex
}

function Get-LastWin32Code {
    return [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
}

function Close-ServiceHandleSafe {
    param([IntPtr]$Handle)
    if ($Handle -and $Handle -ne [IntPtr]::Zero) {
        [void][NativeServiceApi]::CloseServiceHandle($Handle)
    }
}

function Get-BinPathFromScArgs {
    param([string[]]$ScArgs)
    for ($i = 0; $i -lt $ScArgs.Count; $i++) {
        if ($ScArgs[$i] -ieq "binPath=" -and $i + 1 -lt $ScArgs.Count) {
            return $ScArgs[$i + 1].Trim('"')
        }
        if ($ScArgs[$i] -match '^binPath=\s*(.+)$') {
            return $Matches[1].Trim('"')
        }
    }
    return $null
}

function Get-ServiceStateName {
    param([int]$State)
    switch ($State) {
        1 { "STOPPED" }
        2 { "START_PENDING" }
        3 { "STOP_PENDING" }
        4 { "RUNNING" }
        5 { "CONTINUE_PENDING" }
        6 { "PAUSE_PENDING" }
        7 { "PAUSED" }
        default { "UNKNOWN" }
    }
}

function Get-DriverServiceState {
    param([string]$ServiceName)

    $scmHandle = [IntPtr]::Zero
    $svcHandle = [IntPtr]::Zero

    try {
        $scmHandle = [NativeServiceApi]::OpenSCManager($null, $null, $SC_MANAGER_ALL_ACCESS)
        if ($scmHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em OpenSCManager" -Code (Get-LastWin32Code))
        }

        $svcHandle = [NativeServiceApi]::OpenService($scmHandle, $ServiceName, $SERVICE_QUERY_STATUS)
        if ($svcHandle -eq [IntPtr]::Zero) {
            $openCode = Get-LastWin32Code
            if ($openCode -eq 1060) {
                return @{ Exists = $false; CurrentState = 0; StateName = "NOT_FOUND" }
            }
            throw (New-Win32Failure -Context "Falha em OpenService para '$ServiceName'" -Code $openCode)
        }

        $bytesNeeded = 0
        [void][NativeServiceApi]::QueryServiceStatusEx(
            $svcHandle,
            $SC_STATUS_PROCESS_INFO,
            [IntPtr]::Zero,
            0,
            [ref]$bytesNeeded
        )

        if ($bytesNeeded -le 0) {
            throw (New-Win32Failure -Context "Falha a preparar QueryServiceStatusEx" -Code (Get-LastWin32Code))
        }

        $buffer = [System.Runtime.InteropServices.Marshal]::AllocHGlobal($bytesNeeded)
        try {
            $ok = [NativeServiceApi]::QueryServiceStatusEx(
                $svcHandle,
                $SC_STATUS_PROCESS_INFO,
                $buffer,
                $bytesNeeded,
                [ref]$bytesNeeded
            )
            if (-not $ok) {
                throw (New-Win32Failure -Context "Falha em QueryServiceStatusEx" -Code (Get-LastWin32Code))
            }

            $status = [System.Runtime.InteropServices.Marshal]::PtrToStructure(
                $buffer,
                [type]'NativeServiceApi+SERVICE_STATUS_PROCESS'
            )
        }
        finally {
            [System.Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)
        }

        return @{
            Exists       = $true
            CurrentState = $status.dwCurrentState
            StateName    = Get-ServiceStateName -State $status.dwCurrentState
        }
    }
    finally {
        Close-ServiceHandleSafe -Handle $svcHandle
        Close-ServiceHandleSafe -Handle $scmHandle
    }
}

function Wait-DriverServiceState {
    param(
        [string]$ServiceName,
        [int]$TargetState,
        [int]$TimeoutMs = 6000
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        $state = Get-DriverServiceState -ServiceName $ServiceName
        if (-not $state.Exists) { return $false }
        if ($state.CurrentState -eq $TargetState) { return $true }
        Start-Sleep -Milliseconds 150
    }

    return $false
}

function New-DriverServiceNative {
    param(
        [string]$ServiceName,
        [string]$BinaryPath
    )

    $scmHandle = [IntPtr]::Zero
    $svcHandle = [IntPtr]::Zero

    try {
        $scmHandle = [NativeServiceApi]::OpenSCManager($null, $null, $SC_MANAGER_ALL_ACCESS)
        if ($scmHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em OpenSCManager" -Code (Get-LastWin32Code))
        }

        $svcHandle = [NativeServiceApi]::CreateService(
            $scmHandle,
            $ServiceName,
            $ServiceName,
            $SERVICE_ALL_ACCESS,
            $SERVICE_KERNEL_DRIVER,
            $SERVICE_DEMAND_START,
            $SERVICE_ERROR_NORMAL,
            $BinaryPath,
            $null,
            [IntPtr]::Zero,
            $null,
            $null,
            $null
        )

        if ($svcHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em CreateService para '$ServiceName'" -Code (Get-LastWin32Code))
        }
    }
    finally {
        Close-ServiceHandleSafe -Handle $svcHandle
        Close-ServiceHandleSafe -Handle $scmHandle
    }
}

function Set-DriverServiceConfigNative {
    param(
        [string]$ServiceName,
        [string]$BinaryPath
    )

    $scmHandle = [IntPtr]::Zero
    $svcHandle = [IntPtr]::Zero

    try {
        $scmHandle = [NativeServiceApi]::OpenSCManager($null, $null, $SC_MANAGER_ALL_ACCESS)
        if ($scmHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em OpenSCManager" -Code (Get-LastWin32Code))
        }

        $svcHandle = [NativeServiceApi]::OpenService($scmHandle, $ServiceName, $SERVICE_CHANGE_CONFIG)
        if ($svcHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em OpenService para '$ServiceName'" -Code (Get-LastWin32Code))
        }

        $ok = [NativeServiceApi]::ChangeServiceConfig(
            $svcHandle,
            $SERVICE_KERNEL_DRIVER,
            $SERVICE_DEMAND_START,
            $SERVICE_ERROR_NORMAL,
            $BinaryPath,
            $null,
            [IntPtr]::Zero,
            $null,
            $null,
            $null,
            $ServiceName
        )

        if (-not $ok) {
            throw (New-Win32Failure -Context "Falha em ChangeServiceConfig para '$ServiceName'" -Code (Get-LastWin32Code))
        }
    }
    finally {
        Close-ServiceHandleSafe -Handle $svcHandle
        Close-ServiceHandleSafe -Handle $scmHandle
    }
}

function Start-DriverServiceNative {
    param([string]$ServiceName)

    $scmHandle = [IntPtr]::Zero
    $svcHandle = [IntPtr]::Zero

    try {
        $scmHandle = [NativeServiceApi]::OpenSCManager($null, $null, $SC_MANAGER_ALL_ACCESS)
        if ($scmHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em OpenSCManager" -Code (Get-LastWin32Code))
        }

        $svcHandle = [NativeServiceApi]::OpenService(
            $scmHandle,
            $ServiceName,
            ($SERVICE_START -bor $SERVICE_QUERY_STATUS)
        )
        if ($svcHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em OpenService para '$ServiceName'" -Code (Get-LastWin32Code))
        }

        $ok = [NativeServiceApi]::StartService($svcHandle, 0, $null)
        if (-not $ok) {
            $startCode = Get-LastWin32Code
            if ($startCode -eq 1056) {
                return @{ ExitCode = 1056; Output = "1056: instancia do servico ja esta em execucao" }
            }
            throw (New-Win32Failure -Context "Falha em StartService para '$ServiceName'" -Code $startCode)
        }

        [void](Wait-DriverServiceState -ServiceName $ServiceName -TargetState $SERVICE_RUNNING)
        return @{ ExitCode = 0; Output = "SERVICE_NAME: $ServiceName`r`nSTATE              : 4  RUNNING" }
    }
    finally {
        Close-ServiceHandleSafe -Handle $svcHandle
        Close-ServiceHandleSafe -Handle $scmHandle
    }
}

function Stop-DriverServiceNative {
    param([string]$ServiceName)

    $scmHandle = [IntPtr]::Zero
    $svcHandle = [IntPtr]::Zero

    try {
        $scmHandle = [NativeServiceApi]::OpenSCManager($null, $null, $SC_MANAGER_ALL_ACCESS)
        if ($scmHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em OpenSCManager" -Code (Get-LastWin32Code))
        }

        $svcHandle = [NativeServiceApi]::OpenService(
            $scmHandle,
            $ServiceName,
            ($SERVICE_STOP -bor $SERVICE_QUERY_STATUS)
        )
        if ($svcHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em OpenService para '$ServiceName'" -Code (Get-LastWin32Code))
        }

        $svcStatus = New-Object 'NativeServiceApi+SERVICE_STATUS'
        $ok = [NativeServiceApi]::ControlService($svcHandle, $SERVICE_CONTROL_STOP, [ref]$svcStatus)
        if (-not $ok) {
            $stopCode = Get-LastWin32Code
            if ($stopCode -eq 1062) {
                return @{ ExitCode = 1062; Output = "1062: servico nao estava iniciado" }
            }
            throw (New-Win32Failure -Context "Falha em ControlService(STOP) para '$ServiceName'" -Code $stopCode)
        }

        [void](Wait-DriverServiceState -ServiceName $ServiceName -TargetState $SERVICE_STOPPED)
        return @{ ExitCode = 0; Output = "SERVICE_NAME: $ServiceName`r`nSTATE              : 1  STOPPED" }
    }
    finally {
        Close-ServiceHandleSafe -Handle $svcHandle
        Close-ServiceHandleSafe -Handle $scmHandle
    }
}

function Remove-ServiceRegistryTrace {
    param([string]$ServiceName)

    $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName"
    for ($i = 0; $i -lt 12; $i++) {
        if (-not (Test-Path $regPath)) {
            return
        }

        try {
            Remove-Item -Path $regPath -Recurse -Force -ErrorAction Stop
            return
        }
        catch {
            Start-Sleep -Milliseconds 120
        }
    }
}

function Remove-DriverFileWithRetry {
    param(
        [string]$FilePath,
        [int]$MaxRetries = 10,
        [int]$DelayMs = 500
    )

    for ($i = 0; $i -lt $MaxRetries; $i++) {
        if (-not (Test-Path $FilePath)) { return $true }
        try {
            Remove-Item -Path $FilePath -Force -ErrorAction Stop
            return $true
        }
        catch {
            Start-Sleep -Milliseconds $DelayMs
        }
    }
    return $false
}

function Stop-TransientDriver {
    param(
        [string]$ServiceName,
        [string]$BinaryPath
    )

    # Try 1: SCM ControlService (works if SCM still tracks the running service)
    $scmHandle = [IntPtr]::Zero
    $svcHandle = [IntPtr]::Zero
    $stoppedViaSCM = $false

    try {
        $scmHandle = [NativeServiceApi]::OpenSCManager($null, $null, $SC_MANAGER_ALL_ACCESS)
        if ($scmHandle -ne [IntPtr]::Zero) {
            $svcHandle = [NativeServiceApi]::OpenService(
                $scmHandle, $ServiceName, ($SERVICE_STOP -bor $SERVICE_QUERY_STATUS))
            if ($svcHandle -ne [IntPtr]::Zero) {
                $svcStatus = New-Object 'NativeServiceApi+SERVICE_STATUS'
                $ok = [NativeServiceApi]::ControlService(
                    $svcHandle, $SERVICE_CONTROL_STOP, [ref]$svcStatus)
                if ($ok) {
                    $stoppedViaSCM = $true
                    [void](Wait-DriverServiceState -ServiceName $ServiceName -TargetState $SERVICE_STOPPED)
                }
            }
        }
    }
    finally {
        Close-ServiceHandleSafe -Handle $svcHandle
        Close-ServiceHandleSafe -Handle $scmHandle
    }

    if ($stoppedViaSCM) { return $true }

    # Try 2: NtUnloadDriver (fallback when SCM entry is gone)
    $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName"
    $needsCleanup = $false

    if (-not (Test-Path $regPath)) {
        New-Item -Path $regPath -Force | Out-Null
        $ntPath = "\??\$BinaryPath"
        New-ItemProperty -Path $regPath -Name "ImagePath"    -Value $ntPath -PropertyType ExpandString -Force | Out-Null
        New-ItemProperty -Path $regPath -Name "Type"         -Value 1       -PropertyType DWord        -Force | Out-Null
        New-ItemProperty -Path $regPath -Name "Start"        -Value 3       -PropertyType DWord        -Force | Out-Null
        New-ItemProperty -Path $regPath -Name "ErrorControl" -Value 0       -PropertyType DWord        -Force | Out-Null
        $needsCleanup = $true
    }

    $unicodeStr = New-Object 'NativeNtApi+UNICODE_STRING'
    $ntRegPath = "\Registry\Machine\SYSTEM\CurrentControlSet\Services\$ServiceName"
    [NativeNtApi]::RtlInitUnicodeString([ref]$unicodeStr, $ntRegPath)
    $ntStatus = [NativeNtApi]::NtUnloadDriver([ref]$unicodeStr)

    if ($needsCleanup) {
        Remove-Item -Path $regPath -Recurse -Force -ErrorAction SilentlyContinue
    }

    return ($ntStatus -eq 0)
}

function Delete-DriverServiceNative {
    param([string]$ServiceName)

    $scmHandle = [IntPtr]::Zero
    $svcHandle = [IntPtr]::Zero

    try {
        $scmHandle = [NativeServiceApi]::OpenSCManager($null, $null, $SC_MANAGER_ALL_ACCESS)
        if ($scmHandle -eq [IntPtr]::Zero) {
            throw (New-Win32Failure -Context "Falha em OpenSCManager" -Code (Get-LastWin32Code))
        }

        $svcHandle = [NativeServiceApi]::OpenService($scmHandle, $ServiceName, $DELETE_ACCESS)
        if ($svcHandle -eq [IntPtr]::Zero) {
            $openCode = Get-LastWin32Code
            if ($openCode -eq 1060) {
                Remove-ServiceRegistryTrace -ServiceName $ServiceName
                return @{ ExitCode = 1060; Output = "1060: servico nao existe" }
            }
            throw (New-Win32Failure -Context "Falha em OpenService para '$ServiceName'" -Code $openCode)
        }

        $ok = [NativeServiceApi]::DeleteService($svcHandle)
        if (-not $ok) {
            $deleteCode = Get-LastWin32Code
            if ($deleteCode -ne 1072) {
                throw (New-Win32Failure -Context "Falha em DeleteService para '$ServiceName'" -Code $deleteCode)
            }
        }

        return @{ ExitCode = 0; Output = "Servico removido" }
    }
    finally {
        Close-ServiceHandleSafe -Handle $svcHandle
        Close-ServiceHandleSafe -Handle $scmHandle
        Remove-ServiceRegistryTrace -ServiceName $ServiceName
    }
}

function Invoke-SC {
    param([string[]]$ScArgs)

    if (-not $ScArgs -or $ScArgs.Count -lt 2) {
        return @{ ExitCode = 87; Output = "Parametros invalidos" }
    }

    $command = $ScArgs[0].ToLowerInvariant()
    $svc     = $ScArgs[1]

    try {
        switch ($command) {
            "query" {
                $state = Get-DriverServiceState -ServiceName $svc
                if (-not $state.Exists) {
                    return @{ ExitCode = 1060; Output = "1060: servico nao existe" }
                }

                return @{
                    ExitCode = 0
                    Output   = "SERVICE_NAME: $svc`r`nSTATE              : $($state.CurrentState)  $($state.StateName)"
                }
            }
            "create" {
                $binPath = Get-BinPathFromScArgs -ScArgs $ScArgs
                if (-not $binPath) {
                    return @{ ExitCode = 87; Output = "binPath em falta" }
                }

                New-DriverServiceNative -ServiceName $svc -BinaryPath $binPath
                return @{ ExitCode = 0; Output = "CreateService SUCCESS" }
            }
            "config" {
                $binPath = Get-BinPathFromScArgs -ScArgs $ScArgs
                if (-not $binPath) {
                    return @{ ExitCode = 87; Output = "binPath em falta" }
                }

                Set-DriverServiceConfigNative -ServiceName $svc -BinaryPath $binPath
                return @{ ExitCode = 0; Output = "ChangeServiceConfig SUCCESS" }
            }
            "start" {
                return Start-DriverServiceNative -ServiceName $svc
            }
            "stop" {
                return Stop-DriverServiceNative -ServiceName $svc
            }
            "delete" {
                return Delete-DriverServiceNative -ServiceName $svc
            }
            default {
                return @{ ExitCode = 87; Output = "Comando nao suportado: $command" }
            }
        }
    }
    catch {
        $code = if ($_.Exception.Data.Contains("Win32Code")) {
            [int]$_.Exception.Data["Win32Code"]
        } else {
            1
        }
        return @{ ExitCode = $code; Output = $_.Exception.Message }
    }
}

# ── Helper: switch page ────────────────────────────────
function Show-Page {
    param([string]$PageName)
    $pnlSelectFile.Visible  = ($PageName -eq "select")
    $pnlFileSelected.Visible = ($PageName -eq "loaded")
    $pnlLoading.Visible     = ($PageName -eq "loading")
    $pnlResult.Visible      = ($PageName -eq "result")
    $pnlActive.Visible      = ($PageName -eq "active")
    $form.Refresh()
}

# ── Title (always visible) ─────────────────────────────
[int]$y = 30

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text      = "Driver Loader"
$lblTitle.Font      = $TitleFont
$lblTitle.ForeColor = [System.Drawing.Color]::White
$lblTitle.TextAlign = "MiddleCenter"
$lblTitle.Location  = New-Object System.Drawing.Point(0, $y)
$lblTitle.Size      = New-Object System.Drawing.Size($formW, 36)
$form.Controls.Add($lblTitle)
$y += 38

$lblSub = New-Object System.Windows.Forms.Label
$lblSub.Text      = "Windows kernel driver manager"
$lblSub.Font      = $SubFont
$lblSub.ForeColor = [System.Drawing.Color]::FromArgb(85, 85, 85)
$lblSub.TextAlign = "MiddleCenter"
$lblSub.Location  = New-Object System.Drawing.Point(0, $y)
$lblSub.Size      = New-Object System.Drawing.Size($formW, 20)
$form.Controls.Add($lblSub)
$y += 40

[int]$contentY = $y
[int]$contentH = $formH - $contentY - 20

# ════════════════════════════════════════════════════════
#  PAGE 1 — Selecionar ficheiro
# ════════════════════════════════════════════════════════
$pnlSelectFile = New-Object System.Windows.Forms.Panel
$pnlSelectFile.Location = New-Object System.Drawing.Point(0, $contentY)
$pnlSelectFile.Size     = New-Object System.Drawing.Size($formW, $contentH)
$pnlSelectFile.BackColor = $BG

[int]$btnSelW = 280
[int]$btnSelH = 50
[int]$btnSelX = [int][math]::Floor(($formW - $btnSelW) / 2)
[int]$btnSelY = [int][math]::Floor(($contentH - $btnSelH) / 2)

$btnSelectFile = New-Object System.Windows.Forms.Button
$btnSelectFile.Text      = "Selecionar ficheiro .sys"
$btnSelectFile.Font      = $BtnFont
$btnSelectFile.FlatStyle = "Flat"
$btnSelectFile.FlatAppearance.BorderColor = $BorderBtn
$btnSelectFile.FlatAppearance.BorderSize  = 1
$btnSelectFile.BackColor = [System.Drawing.Color]::FromArgb(26, 26, 26)
$btnSelectFile.ForeColor = $White
$btnSelectFile.Location  = New-Object System.Drawing.Point($btnSelX, $btnSelY)
$btnSelectFile.Size      = New-Object System.Drawing.Size($btnSelW, $btnSelH)
$btnSelectFile.Cursor    = [System.Windows.Forms.Cursors]::Hand
$pnlSelectFile.Controls.Add($btnSelectFile)
$form.Controls.Add($pnlSelectFile)

# ════════════════════════════════════════════════════════
#  PAGE 2 — Ficheiro selecionado + Load
# ════════════════════════════════════════════════════════
$pnlFileSelected = New-Object System.Windows.Forms.Panel
$pnlFileSelected.Location = New-Object System.Drawing.Point(0, $contentY)
$pnlFileSelected.Size     = New-Object System.Drawing.Size($formW, $contentH)
$pnlFileSelected.BackColor = $BG
$pnlFileSelected.Visible   = $false

[int]$fy = 30

$lblFileName = New-Object System.Windows.Forms.Label
$lblFileName.Text      = ""
$lblFileName.Font      = $FileFont
$lblFileName.ForeColor = $Green
$lblFileName.TextAlign = "MiddleCenter"
$lblFileName.Location  = New-Object System.Drawing.Point($pad, $fy)
$lblFileName.Size      = New-Object System.Drawing.Size($innerW, 28)
$pnlFileSelected.Controls.Add($lblFileName)
$fy += 40

# ── Transient mode toggle ──
$chkTransient = New-Object System.Windows.Forms.CheckBox
$chkTransient.Text      = "  Modo Transient (testes rapidos)"
$chkTransient.Font      = $SmallFont
$chkTransient.ForeColor = $Gray
$chkTransient.BackColor = $BG
$chkTransient.AutoSize  = $true
$chkTransient.Location  = New-Object System.Drawing.Point(([int][math]::Floor(($formW - 260) / 2)), $fy)
$chkTransient.Cursor    = [System.Windows.Forms.Cursors]::Hand
$pnlFileSelected.Controls.Add($chkTransient)
$fy += 26

$chkDeleteSys = New-Object System.Windows.Forms.CheckBox
$chkDeleteSys.Text      = "  Eliminar .sys apos load"
$chkDeleteSys.Font      = $SmallFont
$chkDeleteSys.ForeColor = [System.Drawing.Color]::FromArgb(70, 70, 70)
$chkDeleteSys.BackColor = $BG
$chkDeleteSys.AutoSize  = $true
$chkDeleteSys.Enabled   = $false
$chkDeleteSys.Location  = New-Object System.Drawing.Point(([int][math]::Floor(($formW - 260) / 2 + 18)), $fy)
$chkDeleteSys.Cursor    = [System.Windows.Forms.Cursors]::Hand
$pnlFileSelected.Controls.Add($chkDeleteSys)
$fy += 30

$chkTransient.Add_CheckedChanged({
    $chkDeleteSys.Enabled = $chkTransient.Checked
    if ($chkTransient.Checked) {
        $chkDeleteSys.ForeColor = $Gray
    } else {
        $chkDeleteSys.Checked   = $false
        $chkDeleteSys.ForeColor = [System.Drawing.Color]::FromArgb(70, 70, 70)
    }
})

[int]$btnLoadW = 200
[int]$btnLoadH = 50
[int]$btnLoadX = [int][math]::Floor(($formW - $btnLoadW) / 2)

$btnLoad = New-Object System.Windows.Forms.Button
$btnLoad.Text      = "Load"
$btnLoad.Font      = $BtnFont
$btnLoad.FlatStyle = "Flat"
$btnLoad.FlatAppearance.BorderColor = [System.Drawing.Color]::White
$btnLoad.FlatAppearance.BorderSize  = 1
$btnLoad.BackColor = [System.Drawing.Color]::White
$btnLoad.ForeColor = $BG
$btnLoad.Location  = New-Object System.Drawing.Point($btnLoadX, $fy)
$btnLoad.Size      = New-Object System.Drawing.Size($btnLoadW, $btnLoadH)
$btnLoad.Cursor    = [System.Windows.Forms.Cursors]::Hand
$pnlFileSelected.Controls.Add($btnLoad)
$fy += 64

$lblChange = New-Object System.Windows.Forms.Label
$lblChange.Text      = "Alterar ficheiro"
$lblChange.Font      = $SmallFont
$lblChange.ForeColor = $Gray
$lblChange.TextAlign = "MiddleCenter"
$lblChange.Location  = New-Object System.Drawing.Point($pad, $fy)
$lblChange.Size      = New-Object System.Drawing.Size($innerW, 20)
$lblChange.Cursor    = [System.Windows.Forms.Cursors]::Hand
$pnlFileSelected.Controls.Add($lblChange)
$form.Controls.Add($pnlFileSelected)

# ════════════════════════════════════════════════════════
#  PAGE 3 — Loading with real-time step log
# ════════════════════════════════════════════════════════
$pnlLoading = New-Object System.Windows.Forms.Panel
$pnlLoading.Location  = New-Object System.Drawing.Point(0, $contentY)
$pnlLoading.Size      = New-Object System.Drawing.Size($formW, $contentH)
$pnlLoading.BackColor = $BG
$pnlLoading.Visible   = $false

[int]$loadTxtY = 16

$lblLoadingText = New-Object System.Windows.Forms.Label
$lblLoadingText.Text      = "A carregar driver"
$lblLoadingText.Font      = $MsgFont
$lblLoadingText.ForeColor = $Amber
$lblLoadingText.TextAlign = "MiddleCenter"
$lblLoadingText.Location  = New-Object System.Drawing.Point(0, $loadTxtY)
$lblLoadingText.Size      = New-Object System.Drawing.Size($formW, 30)
$pnlLoading.Controls.Add($lblLoadingText)

[int]$dotsY = $loadTxtY + 28

$lblDots = New-Object System.Windows.Forms.Label
$lblDots.Text      = ""
$lblDots.Font      = $MsgFont
$lblDots.ForeColor = $Amber
$lblDots.TextAlign = "MiddleCenter"
$lblDots.Location  = New-Object System.Drawing.Point(0, $dotsY)
$lblDots.Size      = New-Object System.Drawing.Size($formW, 20)
$pnlLoading.Controls.Add($lblDots)

$script:dotCount = 0
$timerDots = New-Object System.Windows.Forms.Timer
$timerDots.Interval = 400
$timerDots.Add_Tick({
    $script:dotCount = ($script:dotCount + 1) % 4
    $lblDots.Text = "." * $script:dotCount
})

# Step-by-step log area
[int]$stepLogY = $dotsY + 36
[int]$stepLogH = $contentH - $stepLogY - 10

$txtStepLog = New-Object System.Windows.Forms.RichTextBox
$txtStepLog.ReadOnly    = $true
$txtStepLog.BackColor   = [System.Drawing.Color]::FromArgb(14, 14, 14)
$txtStepLog.ForeColor   = $Gray
$txtStepLog.Font        = $DetailFont
$txtStepLog.BorderStyle = "None"
$txtStepLog.ScrollBars  = "Vertical"
$txtStepLog.Location    = New-Object System.Drawing.Point($pad, $stepLogY)
$txtStepLog.Size        = New-Object System.Drawing.Size($innerW, $stepLogH)
$pnlLoading.Controls.Add($txtStepLog)

function Add-StepLog {
    param([string]$Msg, [string]$Type)
    $time  = Get-Date -Format "HH:mm:ss"
    $color = switch ($Type) {
        "ok"   { $Green }
        "err"  { $Red }
        "warn" { $Amber }
        default { [System.Drawing.Color]::FromArgb(120, 120, 120) }
    }
    $txtStepLog.SelectionStart  = $txtStepLog.TextLength
    $txtStepLog.SelectionLength = 0
    $txtStepLog.SelectionColor  = $color
    $txtStepLog.AppendText("[$time] $Msg`r`n")
    $txtStepLog.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}

$form.Controls.Add($pnlLoading)

# ════════════════════════════════════════════════════════
#  PAGE 4 — Resultado (sucesso ou erro)
# ════════════════════════════════════════════════════════
$pnlResult = New-Object System.Windows.Forms.Panel
$pnlResult.Location  = New-Object System.Drawing.Point(0, $contentY)
$pnlResult.Size      = New-Object System.Drawing.Size($formW, $contentH)
$pnlResult.BackColor = $BG
$pnlResult.Visible   = $false

[int]$ry = 15

$lblResultIcon = New-Object System.Windows.Forms.Label
$lblResultIcon.Text      = ""
$lblResultIcon.Font      = New-Object System.Drawing.Font("Segoe UI", 28)
$lblResultIcon.TextAlign = "MiddleCenter"
$lblResultIcon.Location  = New-Object System.Drawing.Point(0, $ry)
$lblResultIcon.Size      = New-Object System.Drawing.Size($formW, 50)
$pnlResult.Controls.Add($lblResultIcon)
$ry += 55

$lblResultMsg = New-Object System.Windows.Forms.Label
$lblResultMsg.Text      = ""
$lblResultMsg.Font      = $MsgFont
$lblResultMsg.TextAlign = "MiddleCenter"
$lblResultMsg.Location  = New-Object System.Drawing.Point($pad, $ry)
$lblResultMsg.Size      = New-Object System.Drawing.Size($innerW, 24)
$pnlResult.Controls.Add($lblResultMsg)
$ry += 32

$txtResultDetails = New-Object System.Windows.Forms.TextBox
$txtResultDetails.Multiline   = $true
$txtResultDetails.ReadOnly    = $true
$txtResultDetails.ScrollBars  = "Vertical"
$txtResultDetails.BackColor   = [System.Drawing.Color]::FromArgb(20, 20, 20)
$txtResultDetails.ForeColor   = $Gray
$txtResultDetails.Font        = $DetailFont
$txtResultDetails.BorderStyle = "FixedSingle"
$txtResultDetails.Location    = New-Object System.Drawing.Point($pad, $ry)
$txtResultDetails.Size        = New-Object System.Drawing.Size($innerW, 80)
$txtResultDetails.Visible     = $false
$pnlResult.Controls.Add($txtResultDetails)

[int]$btnCopyW = 160
[int]$btnCopyX = [int][math]::Floor(($formW - $btnCopyW) / 2)
[int]$btnCopyY = $ry + 90

$btnCopyDetails = New-Object System.Windows.Forms.Button
$btnCopyDetails.Text      = "Copiar detalhes"
$btnCopyDetails.Font      = $SmallFont
$btnCopyDetails.FlatStyle = "Flat"
$btnCopyDetails.FlatAppearance.BorderColor = $BorderBtn
$btnCopyDetails.FlatAppearance.BorderSize  = 1
$btnCopyDetails.BackColor = [System.Drawing.Color]::FromArgb(26, 26, 26)
$btnCopyDetails.ForeColor = $White
$btnCopyDetails.Location  = New-Object System.Drawing.Point($btnCopyX, $btnCopyY)
$btnCopyDetails.Size      = New-Object System.Drawing.Size($btnCopyW, 36)
$btnCopyDetails.Cursor    = [System.Windows.Forms.Cursors]::Hand
$btnCopyDetails.Visible   = $false
$pnlResult.Controls.Add($btnCopyDetails)

[int]$btnRetryY = $btnCopyY + 44

$btnRetry = New-Object System.Windows.Forms.Button
$btnRetry.Text      = "Voltar"
$btnRetry.Font      = $SmallFont
$btnRetry.FlatStyle = "Flat"
$btnRetry.FlatAppearance.BorderColor = $BorderBtn
$btnRetry.FlatAppearance.BorderSize  = 1
$btnRetry.BackColor = [System.Drawing.Color]::FromArgb(26, 26, 26)
$btnRetry.ForeColor = $Gray
$btnRetry.Location  = New-Object System.Drawing.Point($btnCopyX, $btnRetryY)
$btnRetry.Size      = New-Object System.Drawing.Size($btnCopyW, 36)
$btnRetry.Cursor    = [System.Windows.Forms.Cursors]::Hand
$btnRetry.Visible   = $false
$pnlResult.Controls.Add($btnRetry)

$form.Controls.Add($pnlResult)

# ════════════════════════════════════════════════════════
#  PAGE 5 — Driver ativo: Ativar / Desativar
# ════════════════════════════════════════════════════════
$pnlActive = New-Object System.Windows.Forms.Panel
$pnlActive.Location  = New-Object System.Drawing.Point(0, $contentY)
$pnlActive.Size      = New-Object System.Drawing.Size($formW, $contentH)
$pnlActive.BackColor = $BG
$pnlActive.Visible   = $false

[int]$ay = 15

$lblActiveFile = New-Object System.Windows.Forms.Label
$lblActiveFile.Text      = ""
$lblActiveFile.Font      = $FileFont
$lblActiveFile.ForeColor = $Green
$lblActiveFile.TextAlign = "MiddleCenter"
$lblActiveFile.Location  = New-Object System.Drawing.Point($pad, $ay)
$lblActiveFile.Size      = New-Object System.Drawing.Size($innerW, 28)
$pnlActive.Controls.Add($lblActiveFile)
$ay += 26

$lblActiveStatus = New-Object System.Windows.Forms.Label
$lblActiveStatus.Text      = "Driver carregado no kernel"
$lblActiveStatus.Font      = $SmallFont
$lblActiveStatus.ForeColor = $Gray
$lblActiveStatus.TextAlign = "MiddleCenter"
$lblActiveStatus.Location  = New-Object System.Drawing.Point($pad, $ay)
$lblActiveStatus.Size      = New-Object System.Drawing.Size($innerW, 20)
$pnlActive.Controls.Add($lblActiveStatus)
$ay += 50

[int]$btnActW    = 180
[int]$btnActH    = 48
[int]$btnGap     = 16
[int]$totalBtnsW = ($btnActW * 2) + $btnGap
[int]$btnActX    = [int][math]::Floor(($formW - $totalBtnsW) / 2)

$btnAtivar = New-Object System.Windows.Forms.Button
$btnAtivar.Text      = "Ativar"
$btnAtivar.Font      = $BtnFont
$btnAtivar.FlatStyle = "Flat"
$btnAtivar.FlatAppearance.BorderColor = $Green
$btnAtivar.FlatAppearance.BorderSize  = 1
$btnAtivar.BackColor = [System.Drawing.Color]::FromArgb(10, 30, 16)
$btnAtivar.ForeColor = $Green
$btnAtivar.Location  = New-Object System.Drawing.Point($btnActX, $ay)
$btnAtivar.Size      = New-Object System.Drawing.Size($btnActW, $btnActH)
$btnAtivar.Cursor    = [System.Windows.Forms.Cursors]::Hand
$pnlActive.Controls.Add($btnAtivar)

[int]$btnDesX = $btnActX + $btnActW + $btnGap

$btnDesativar = New-Object System.Windows.Forms.Button
$btnDesativar.Text      = "Desativar"
$btnDesativar.Font      = $BtnFont
$btnDesativar.FlatStyle = "Flat"
$btnDesativar.FlatAppearance.BorderColor = $Red
$btnDesativar.FlatAppearance.BorderSize  = 1
$btnDesativar.BackColor = [System.Drawing.Color]::FromArgb(30, 10, 10)
$btnDesativar.ForeColor = $Red
$btnDesativar.Location  = New-Object System.Drawing.Point($btnDesX, $ay)
$btnDesativar.Size      = New-Object System.Drawing.Size($btnActW, $btnActH)
$btnDesativar.Cursor    = [System.Windows.Forms.Cursors]::Hand
$pnlActive.Controls.Add($btnDesativar)

$form.Controls.Add($pnlActive)

# ════════════════════════════════════════════════════════
#  EVENTS
# ════════════════════════════════════════════════════════

# ── Select file ─────────────────────────────────────────
$btnSelectFile.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "System files (*.sys)|*.sys|All files (*.*)|*.*"
    $dlg.Title  = "Selecionar driver .sys"
    if ($dlg.ShowDialog() -eq "OK") {
        $script:DriverPath  = $dlg.FileName
        $script:ServiceName = [System.IO.Path]::GetFileNameWithoutExtension($dlg.FileName)
        $lblFileName.Text   = [System.IO.Path]::GetFileName($dlg.FileName)
        Show-Page "loaded"
    }
})




# ── Change file link ───────────────────────────────────
$lblChange.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "System files (*.sys)|*.sys|All files (*.*)|*.*"
    $dlg.Title  = "Selecionar driver .sys"
    if ($dlg.ShowDialog() -eq "OK") {
        $script:DriverPath  = $dlg.FileName
        $script:ServiceName = [System.IO.Path]::GetFileNameWithoutExtension($dlg.FileName)
        $lblFileName.Text   = [System.IO.Path]::GetFileName($dlg.FileName)
    }
})

# ── Load driver (create/config + start) ────────────────
$btnLoad.Add_Click({
    $script:TransientMode         = $chkTransient.Checked
    $script:DeleteSysFile         = $chkDeleteSys.Checked
    $script:TransientDriverLoaded = $false
    $script:TransientBinaryPath   = $null

    $svc = $script:ServiceName
    if (-not $svc -or $svc -notmatch '^[A-Za-z0-9_.\-]{1,80}$') {
        [System.Windows.Forms.MessageBox]::Show(
            "Nome de servico invalido: $svc", "Erro", "OK", "Error")
        return
    }

    $txtStepLog.Clear()
    Show-Page "loading"
    $timerDots.Start()
    [System.Windows.Forms.Application]::DoEvents()

    Add-StepLog "Ficheiro: $($script:DriverPath)" "info"
    Add-StepLog "Nome do servico: $svc" "info"
    Add-StepLog "" "info"

    # Check if service already exists
    Add-StepLog "A verificar se o servico '$svc' ja existe..." "info"
    $qr = Invoke-SC @("query", $svc)
    [System.Windows.Forms.Application]::DoEvents()

    if ($qr.ExitCode -eq 0) {
        Add-StepLog "Servico encontrado - a reconfigurar..." "warn"
        $r = Invoke-SC @("config", $svc, "type=", "kernel", "start=", "demand",
                         "binPath=", "`"$($script:DriverPath)`"")
        Add-StepLog "SCM API config $svc -> exit code $($r.ExitCode)" "info"
    } else {
        Add-StepLog "Servico nao existe - a criar novo servico..." "info"
        $r = Invoke-SC @("create", $svc, "type=", "kernel", "start=", "demand",
                         "binPath=", "`"$($script:DriverPath)`"")
        Add-StepLog "SCM API create $svc -> exit code $($r.ExitCode)" "info"
    }
    [System.Windows.Forms.Application]::DoEvents()

    if ($r.ExitCode -ne 0) {
        $timerDots.Stop()
        Add-StepLog "ERRO ao registar servico!" "err"
        Add-StepLog $r.Output "err"
        $script:LastError = "Erro ao instalar servico.`r`n`r`nAPI exit code: $($r.ExitCode)`r`n$($r.Output)"
        $lblResultIcon.Text      = "X"
        $lblResultIcon.ForeColor = $Red
        $lblResultMsg.Text       = "Erro ao carregar driver"
        $lblResultMsg.ForeColor  = $Red
        $txtResultDetails.Text    = $script:LastError
        $txtResultDetails.Visible = $true
        $btnCopyDetails.Visible   = $true
        $btnRetry.Visible         = $true
        Show-Page "result"
        return
    }

    Add-StepLog "Servico registado com sucesso." "ok"
    Add-StepLog "" "info"

    # Start the driver
    Add-StepLog "A iniciar driver no kernel..." "info"
    $r = Invoke-SC @("start", $svc)
    Add-StepLog "SCM API start $svc -> exit code $($r.ExitCode)" "info"
    $timerDots.Stop()
    [System.Windows.Forms.Application]::DoEvents()

    if ($r.ExitCode -eq 0 -or $r.Output -match "1056") {
        if ($r.Output -match "1056") {
            Add-StepLog "Driver ja se encontrava ativo." "warn"
        } else {
            Add-StepLog "Driver iniciado com sucesso!" "ok"
        }

        # Verify state
        Add-StepLog "" "info"
        Add-StepLog "A verificar estado do driver..." "info"
        $qr2 = Invoke-SC @("query", $svc)
        if ($qr2.Output -match "RUNNING") {
            Add-StepLog "Estado: RUNNING" "ok"
        } else {
            Add-StepLog "Estado: $($qr2.Output)" "info"
        }
        Add-StepLog "" "info"
        Add-StepLog "Concluido com sucesso!" "ok"
        [System.Windows.Forms.Application]::DoEvents()

        # ── Transient mode: cleanup after successful load ──
        if ($script:TransientMode) {
            Add-StepLog "" "info"
            Add-StepLog "=== Modo Transient ===" "info"

            Add-StepLog "A marcar servico para eliminacao (SCM)..." "info"
            try {
                $delR = Invoke-SC @("delete", $svc)
                Add-StepLog "DeleteService: $($delR.Output)" "ok"
            } catch {
                Add-StepLog "Aviso: DeleteService falhou - $($_.Exception.Message)" "warn"
            }

            Remove-ServiceRegistryTrace -ServiceName $svc
            Add-StepLog "Chave de registo eliminada." "ok"

            if ($script:DeleteSysFile) {
                Add-StepLog "A eliminar ficheiro .sys do disco..." "info"
                $fileOk = Remove-DriverFileWithRetry -FilePath $script:DriverPath
                if ($fileOk) {
                    Add-StepLog "Ficheiro .sys eliminado com sucesso." "ok"
                } else {
                    Add-StepLog "Nao foi possivel eliminar .sys (em uso pelo kernel)." "warn"
                }
            }

            $script:TransientDriverLoaded = $true
            $script:TransientBinaryPath   = $script:DriverPath
            Add-StepLog "Driver permanece carregado no kernel." "ok"
            [System.Windows.Forms.Application]::DoEvents()
        }

        # Small pause so user can read the log
        $timerSuccess = New-Object System.Windows.Forms.Timer
        $timerSuccess.Interval = 1500
        $timerSuccess.Add_Tick({
            $timerSuccess.Stop()
            $timerSuccess.Dispose()
            $lblActiveFile.Text = [System.IO.Path]::GetFileName($script:DriverPath)
            if ($script:TransientDriverLoaded) {
                $lblActiveStatus.Text      = "Driver carregado (modo Transient)"
                $lblActiveStatus.ForeColor = $Green
                $btnAtivar.Enabled = $false
            } else {
                $lblActiveStatus.Text      = "Driver carregado no kernel"
                $lblActiveStatus.ForeColor = $Green
                $btnAtivar.Enabled = $true
            }
            Show-Page "active"
        })
        $timerSuccess.Start()
    } else {
        Add-StepLog "ERRO ao iniciar driver!" "err"
        Add-StepLog $r.Output "err"
        $script:LastError = "Erro ao iniciar driver.`r`n`r`nAPI exit code: $($r.ExitCode)`r`n$($r.Output)"
        $lblResultIcon.Text       = "X"
        $lblResultIcon.ForeColor  = $Red
        $lblResultMsg.Text        = "Erro ao iniciar driver"
        $lblResultMsg.ForeColor   = $Red
        $txtResultDetails.Text    = $script:LastError
        $txtResultDetails.Visible = $true
        $btnCopyDetails.Visible   = $true
        $btnRetry.Visible         = $true
        Show-Page "result"
    }
})

# ── Copy error details ─────────────────────────────────
$btnCopyDetails.Add_Click({
    if ($script:LastError) {
        [System.Windows.Forms.Clipboard]::SetText($script:LastError)
        $btnCopyDetails.Text = "Copiado!"
        $form.Refresh()
    }
})

# ── Back to file-selected page ─────────────────────────
$btnRetry.Add_Click({
    $txtResultDetails.Visible = $false
    $btnCopyDetails.Visible   = $false
    $btnCopyDetails.Text      = "Copiar detalhes"
    $btnRetry.Visible         = $false
    Show-Page "loaded"
})

# ── Ativar (start) ─────────────────────────────────────
$btnAtivar.Add_Click({
    $svc = $script:ServiceName
    $r = Invoke-SC @("start", $svc)
    if ($r.ExitCode -eq 0 -or $r.Output -match "1056") {
        $lblActiveStatus.Text      = "Driver ativo"
        $lblActiveStatus.ForeColor = $Green
    } else {
        $lblActiveStatus.Text      = "Erro: $($r.Output)"
        $lblActiveStatus.ForeColor = $Red
    }
    $form.Refresh()
})

# ── Desativar (stop + delete) ──────────────────────────
$btnDesativar.Add_Click({
    $svc = $script:ServiceName

    if ($script:TransientDriverLoaded) {
        # Transient unload: SCM entry may be gone, use fallback
        $lblActiveStatus.Text      = "A parar driver (Transient)..."
        $lblActiveStatus.ForeColor = $Amber
        $form.Refresh()
        [System.Windows.Forms.Application]::DoEvents()

        $stopped = Stop-TransientDriver -ServiceName $svc -BinaryPath $script:TransientBinaryPath

        # Clean any remaining traces
        Remove-ServiceRegistryTrace -ServiceName $svc
        if ($script:TransientBinaryPath -and (Test-Path $script:TransientBinaryPath)) {
            Remove-DriverFileWithRetry -FilePath $script:TransientBinaryPath | Out-Null
        }

        $script:TransientDriverLoaded = $false
        $script:TransientBinaryPath   = $null
        $btnAtivar.Enabled = $true

        if ($stopped) {
            $lblActiveStatus.Text      = "Driver desativado (Transient)"
            $lblActiveStatus.ForeColor = $Gray
            $form.Refresh()
            [System.Windows.Forms.Application]::DoEvents()
            $script:DriverPath  = $null
            $script:ServiceName = $null
            Show-Page "select"
        } else {
            $lblActiveStatus.Text      = "Erro ao parar driver Transient"
            $lblActiveStatus.ForeColor = $Red
            $form.Refresh()
        }
    } else {
        # Standard unload: stop + delete via SCM
        Invoke-SC @("stop", $svc) | Out-Null
        $r = Invoke-SC @("delete", $svc)
        if ($r.ExitCode -eq 0 -or $r.Output -match "1060") {
            $lblActiveStatus.Text      = "Driver desativado e removido"
            $lblActiveStatus.ForeColor = $Gray
            $form.Refresh()
            [System.Windows.Forms.Application]::DoEvents()
            $script:DriverPath  = $null
            $script:ServiceName = $null
            Show-Page "select"
        } else {
            $lblActiveStatus.Text      = "Erro: $($r.Output)"
            $lblActiveStatus.ForeColor = $Red
            $form.Refresh()
        }
    }
})

# ── Run ─────────────────────────────────────────────────
Show-Page "select"
[System.Windows.Forms.Application]::EnableVisualStyles()
$form.ShowDialog() | Out-Null
