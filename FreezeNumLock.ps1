<#
.SYNOPSIS
    Freezes Num Lock in the on position.

.DESCRIPTION
    Two complementary changes:

      1. Startup state - sets InitialKeyboardIndicators to 2147483650 for the
         logon screen and every loaded user profile, so Num Lock is switched on
         at boot and at every sign-in.

      2. Key freeze - adds a Scancode Map entry that remaps scancode 0x45
         (Num Lock) to nothing, so the key can no longer toggle the state, not
         even by accident.

    The Scancode Map is merged, never blindly overwritten: any pre-existing
    remappings on the machine are preserved, and uninstalling removes only the
    Num Lock entry that this script added.

    Requires administrator rights (the script elevates itself) and a reboot for
    the key freeze to take effect.

.PARAMETER Action
    Install   - apply both changes.
    Uninstall - revert both changes.
    Status    - report the current state, changes nothing.
    Omitted   - shows an interactive menu.

.EXAMPLE
    .\FreezeNumLock.ps1 -Action Install

.EXAMPLE
    .\FreezeNumLock.ps1 -Action Status

.NOTES
    The Scancode Map is machine-wide: it affects every keyboard attached to the
    computer, not just one. If Num Lock ever ends up off while the key is
    frozen, use the on-screen keyboard (osk.exe) to switch it back on.
#>

[CmdletBinding()]
param(
    [ValidateSet('Install', 'Uninstall', 'Status')]
    [string]$Action,

    # Set automatically when the script relaunches itself elevated.
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'

# --- Constants ---------------------------------------------------------------

$ScancodeKey      = 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layout'
$ScancodeName     = 'Scancode Map'
$NumLockScancode  = 0x45
$IndicatorsPath   = 'Control Panel\Keyboard'
$IndicatorsName   = 'InitialKeyboardIndicators'
$IndicatorsOn     = '2147483650'   # 0x80000002 = remember state + Num Lock on
$IndicatorsOff    = '2147483648'   # 0x80000000 = remember state only

# --- Console helpers ---------------------------------------------------------

function Write-Title {
    param([string]$Text)
    Write-Host ''
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host "  $('-' * $Text.Length)" -ForegroundColor DarkCyan
}

function Write-Ok    { param([string]$Text) Write-Host "  [ OK ]   $Text" -ForegroundColor Green }
function Write-Info  { param([string]$Text) Write-Host "  [ .. ]   $Text" -ForegroundColor Gray }
function Write-Warn  { param([string]$Text) Write-Host "  [ !! ]   $Text" -ForegroundColor Yellow }
function Write-Fail  { param([string]$Text) Write-Host "  [FAIL]   $Text" -ForegroundColor Red }

# --- Elevation ---------------------------------------------------------------

function Test-Administrator {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-SelfElevate {
    param([string]$RequestedAction)

    Write-Info 'Administrator rights are required. Prompting for elevation...'

    $arguments = @(
        '-NoProfile'
        '-ExecutionPolicy', 'Bypass'
        '-File', ('"{0}"' -f $PSCommandPath)
        '-Elevated'
    )
    if ($RequestedAction) { $arguments += @('-Action', $RequestedAction) }

    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $arguments -ErrorAction Stop
    } catch {
        Write-Fail 'Elevation was refused or cancelled. No changes were made.'
        return $false
    }
    return $true
}

# --- Num Lock live state -----------------------------------------------------

if (-not ('FreezeNumLock.Native' -as [type])) {
    Add-Type -Namespace 'FreezeNumLock' -Name 'Native' -MemberDefinition @'
[DllImport("user32.dll")]
public static extern short GetKeyState(int nVirtKey);

[DllImport("user32.dll")]
public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, System.UIntPtr dwExtraInfo);
'@
}

function Test-NumLockOn {
    return ([FreezeNumLock.Native]::GetKeyState(0x90) -band 1) -eq 1
}

function Enable-NumLockNow {
    if (Test-NumLockOn) { return }
    # Press and release Num Lock (VK 0x90); 0x0002 = KEYEVENTF_KEYUP.
    [FreezeNumLock.Native]::keybd_event(0x90, 0x45, 0, [UIntPtr]::Zero)
    [FreezeNumLock.Native]::keybd_event(0x90, 0x45, 2, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 150
}

# --- Scancode Map parsing ----------------------------------------------------

# Layout of the binary blob (little-endian):
#   bytes  0-3   header version    (zero)
#   bytes  4-7   header flags      (zero)
#   bytes  8-11  entry count       (mappings + 1 terminator)
#   bytes 12..   mappings, 4 bytes each: [new low][new high][old low][old high]
#   last 4       terminator        (zero)

function Get-ScancodeEntries {
    $raw = $null
    try {
        $raw = (Get-ItemProperty -Path $ScancodeKey -Name $ScancodeName -ErrorAction Stop).$ScancodeName
    } catch {
        return @()
    }
    if (-not $raw -or $raw.Length -lt 20) { return @() }

    $entries = @()
    # Skip the 12-byte header, stop before the 4-byte terminator.
    for ($i = 12; $i -le $raw.Length - 8; $i += 4) {
        $new = $raw[$i]     -bor ($raw[$i + 1] -shl 8)
        $old = $raw[$i + 2] -bor ($raw[$i + 3] -shl 8)
        if ($new -eq 0 -and $old -eq 0) { continue }
        $entries += [pscustomobject]@{ New = $new; Old = $old }
    }
    return $entries
}

function Set-ScancodeEntries {
    param([object[]]$Entries)

    if (-not $Entries -or $Entries.Count -eq 0) {
        # No mappings left: remove the value entirely rather than leaving an
        # empty map behind.
        Remove-ItemProperty -Path $ScancodeKey -Name $ScancodeName -ErrorAction SilentlyContinue
        return
    }

    $bytes = New-Object System.Collections.Generic.List[byte]
    0..7 | ForEach-Object { $bytes.Add(0) }              # version + flags

    $count = $Entries.Count + 1                           # + terminator
    $bytes.Add([byte]($count -band 0xFF))
    $bytes.Add([byte](($count -shr 8)  -band 0xFF))
    $bytes.Add([byte](($count -shr 16) -band 0xFF))
    $bytes.Add([byte](($count -shr 24) -band 0xFF))

    foreach ($e in $Entries) {
        $bytes.Add([byte]($e.New -band 0xFF))
        $bytes.Add([byte](($e.New -shr 8) -band 0xFF))
        $bytes.Add([byte]($e.Old -band 0xFF))
        $bytes.Add([byte](($e.Old -shr 8) -band 0xFF))
    }

    0..3 | ForEach-Object { $bytes.Add(0) }              # terminator

    Set-ItemProperty -Path $ScancodeKey -Name $ScancodeName -Value $bytes.ToArray() -Type Binary -Force
}

function Test-NumLockKeyFrozen {
    $entries = Get-ScancodeEntries
    foreach ($e in $entries) {
        if ($e.Old -eq $NumLockScancode -and $e.New -eq 0) { return $true }
    }
    return $false
}

function Backup-ScancodeMap {
    $backupDir = Join-Path (Split-Path -Parent $PSCommandPath) 'backup'
    if (-not (Test-Path $backupDir)) {
        New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    }
    $backupFile = Join-Path $backupDir 'ScancodeMap.original.txt'
    if (Test-Path $backupFile) { return }   # keep the very first backup only

    $raw = $null
    try {
        $raw = (Get-ItemProperty -Path $ScancodeKey -Name $ScancodeName -ErrorAction Stop).$ScancodeName
    } catch { }

    if ($raw) {
        $hex = ($raw | ForEach-Object { $_.ToString('X2') }) -join ' '
    } else {
        $hex = '<no value>'
    }
    "Scancode Map as found before the first install:`r`n$hex" |
        Set-Content -Path $backupFile -Encoding UTF8
}

# --- Startup Num Lock state --------------------------------------------------

function Get-TargetHives {
    # The logon screen (.DEFAULT) plus every real user profile currently loaded.
    Get-ChildItem -Path 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue |
        Where-Object { $_.PSChildName -eq '.DEFAULT' -or $_.PSChildName -match '^S-1-5-21-[\d\-]+$' } |
        ForEach-Object { "Registry::HKEY_USERS\$($_.PSChildName)\$IndicatorsPath" }
}

function Set-StartupNumLock {
    param([string]$Value)

    $changed = 0
    foreach ($path in Get-TargetHives) {
        try {
            if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
            Set-ItemProperty -Path $path -Name $IndicatorsName -Value $Value -Type String -Force
            $changed++
        } catch {
            Write-Warn "Could not update $path"
        }
    }
    return $changed
}

# --- Actions -----------------------------------------------------------------

function Invoke-Status {
    Write-Title 'Current state'

    Write-Host ('  {0,-34} {1}' -f 'Num Lock right now:',
        $(if (Test-NumLockOn) { 'ON' } else { 'OFF' }))

    Write-Host ('  {0,-34} {1}' -f 'Num Lock key frozen:',
        $(if (Test-NumLockKeyFrozen) { 'YES' } else { 'no' }))

    $entries = Get-ScancodeEntries
    $others  = @($entries | Where-Object { $_.Old -ne $NumLockScancode })
    Write-Host ('  {0,-34} {1}' -f 'Other key remappings present:',
        $(if ($others.Count) { "$($others.Count) (left untouched)" } else { 'none' }))

    Write-Host ''
    Write-Host '  Startup state per profile:' -ForegroundColor Gray
    foreach ($path in Get-TargetHives) {
        $value = $null
        try {
            $value = (Get-ItemProperty -Path $path -Name $IndicatorsName -ErrorAction Stop).$IndicatorsName
        } catch { }

        # $IndicatorsPath contains a backslash, so it must be escaped before
        # being used as a regex pattern.
        $suffix = '\\' + [regex]::Escape($IndicatorsPath) + '$'
        $label  = $path -replace '^Registry::HKEY_USERS\\', '' -replace $suffix, ''
        if ($label.Length -gt 40) { $label = $label.Substring(0, 37) + '...' }

        # Bit 1 (value 2) is the Num Lock flag; the high bit only means
        # "remember the state", so test the flag rather than the whole value.
        $verdict = 'not set'
        if ($null -ne $value) {
            $numeric = $null
            try { $numeric = [uint32]$value } catch { }

            if ($null -ne $numeric) {
                $verdict = if ($numeric -band 2) { "forced ON ($value)" }
                           else                  { "not forced ($value)" }
            } else {
                $verdict = "unreadable ($value)"
            }
        }

        Write-Host ('    {0,-42} {1}' -f $label, $verdict)
    }
    Write-Host ''
}

function Invoke-Install {
    Write-Title 'Freezing Num Lock'

    Backup-ScancodeMap
    Write-Ok 'Existing Scancode Map backed up to .\backup\'

    # Make sure Num Lock is on before the key becomes unusable.
    if (-not (Test-NumLockOn)) {
        Enable-NumLockNow
        if (Test-NumLockOn) {
            Write-Ok 'Num Lock was off - switched on for the current session'
        } else {
            Write-Warn 'Num Lock is off and could not be switched on automatically'
        }
    } else {
        Write-Ok 'Num Lock is already on'
    }

    $count = Set-StartupNumLock -Value $IndicatorsOn
    Write-Ok "Startup state forced on for $count profile(s), logon screen included"

    if (Test-NumLockKeyFrozen) {
        Write-Ok 'Num Lock key was already frozen - nothing to change'
    } else {
        $entries = @(Get-ScancodeEntries)
        $entries += [pscustomobject]@{ New = 0; Old = $NumLockScancode }
        Set-ScancodeEntries -Entries $entries

        if (Test-NumLockKeyFrozen) {
            Write-Ok 'Num Lock key frozen (scancode 0x45 -> nothing)'
        } else {
            Write-Fail 'Failed to write the Scancode Map'
            return
        }
    }

    Write-Host ''
    Write-Warn 'REBOOT REQUIRED - the keyboard driver reads the Scancode Map only at startup.'
    Write-Info 'Until then the Num Lock key still works normally.'
}

function Invoke-Uninstall {
    Write-Title 'Unfreezing Num Lock'

    $entries = @(Get-ScancodeEntries)
    $kept    = @($entries | Where-Object { -not ($_.Old -eq $NumLockScancode -and $_.New -eq 0) })

    if ($entries.Count -eq $kept.Count) {
        Write-Info 'Num Lock key was not frozen - nothing to undo there'
    } else {
        Set-ScancodeEntries -Entries $kept
        Write-Ok 'Num Lock key restored'
        if ($kept.Count) {
            Write-Info "$($kept.Count) unrelated remapping(s) preserved"
        }
    }

    $count = Set-StartupNumLock -Value $IndicatorsOff
    Write-Ok "Startup state reset to Windows default for $count profile(s)"

    Write-Host ''
    Write-Warn 'REBOOT REQUIRED for the Num Lock key to respond again.'
}

function Show-Menu {
    Write-Title 'FreezeNumLock'
    Write-Host '  Freezes Num Lock in the on position, so the key can never turn it off.'
    Write-Host ''
    Write-Host '    1  Freeze     - force Num Lock on, freeze the key'
    Write-Host '    2  Unfreeze   - undo everything'
    Write-Host '    3  Status     - show the current state'
    Write-Host '    Q  Quit'
    Write-Host ''

    do {
        $choice = (Read-Host '  Your choice').Trim().ToUpper()
        switch ($choice) {
            '1' { return 'Install' }
            '2' { return 'Uninstall' }
            '3' { return 'Status' }
            'Q' { return $null }
            default { Write-Warn 'Please enter 1, 2, 3 or Q.' }
        }
    } while ($true)
}

# --- Entry point -------------------------------------------------------------

try {
    $host.UI.RawUI.WindowTitle = 'FreezeNumLock'
} catch { }

if (-not $Action) {
    $Action = Show-Menu
    if (-not $Action) {
        Write-Info 'Cancelled. Nothing was changed.'
        exit 0
    }
}

# Status is read-only and works fine without elevation.
if ($Action -ne 'Status' -and -not (Test-Administrator)) {
    $launched = Invoke-SelfElevate -RequestedAction $Action
    exit $(if ($launched) { 0 } else { 1 })
}

$exitCode = 0
try {
    switch ($Action) {
        'Install'   { Invoke-Install;   Invoke-Status }
        'Uninstall' { Invoke-Uninstall; Invoke-Status }
        'Status'    { Invoke-Status }
    }
} catch {
    Write-Fail $_.Exception.Message
    $exitCode = 1
}

# Keep the elevated window open so the user can read the result.
if ($Elevated) {
    Write-Host ''
    Read-Host '  Press Enter to close' | Out-Null
}

exit $exitCode
