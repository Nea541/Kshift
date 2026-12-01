<# Test-only Windows boundary for an isolated pwsh process. This invokes the real
collector file. No Win32, display settings, or Kshift process is touched. #>
param(
    [Parameter(Mandatory)] [string]$Scenario,
    [Parameter(Mandatory)] [string]$FixtureRoot,
    [Parameter(Mandatory)] [string]$EvidenceDir
)
$ErrorActionPreference = 'Stop'

class FixtureDisplayIdentity {
    [string]$DeviceName = '\\.\DISPLAY1' # B can reuse A's GDI device name.
    [string]$SourceAdapter = '0000000000000001'
    [int]$SourceId = 0
    [string]$TargetAdapter = '0000000000000001'
    [int]$TargetId = 1
    [string]$MonitorDevicePath = 'fixture:panel-A'

    [bool] Matches([FixtureDisplayIdentity]$other) {
        return $null -ne $other -and $this.DeviceName -eq $other.DeviceName -and
            $this.SourceAdapter -ceq $other.SourceAdapter -and $this.SourceId -eq $other.SourceId -and
            $this.TargetAdapter -ceq $other.TargetAdapter -and $this.TargetId -eq $other.TargetId -and
            $this.MonitorDevicePath -eq $other.MonitorDevicePath
    }
}

class WindowsDesktopEvidence {
    static [string]$scenario
    static [int]$modeWidth = 1024
    static [bool]$topologyChanged
    static [bool]$replaceAfterRead
    static [bool]$replacement
    static [int]$scale = 100
    static [int]$clientWidth
    static [int]$clientHeight
    static [bool]$editor
    static [string]$tracePath

    static [void] Trace([string]$event) { [IO.File]::AppendAllText([WindowsDesktopEvidence]::tracePath, "$event`n") }
    static [int] LogicalMonitorCount() {
        if ([WindowsDesktopEvidence]::scenario -eq 'multi-monitor' -or [WindowsDesktopEvidence]::topologyChanged) { return 2 }
        return 1
    }
    static [hashtable] GetDisplayTopology() {
        if ([WindowsDesktopEvidence]::scenario -eq 'unknown-topology') { throw 'fixture topology query failed' }
        if ([WindowsDesktopEvidence]::scenario -in @('multi-monitor', 'cloned-monitor') -or [WindowsDesktopEvidence]::topologyChanged) {
            return @{ ActivePaths = 2; Identity = $null }
        }
        $identity = [FixtureDisplayIdentity]::new()
        if ([WindowsDesktopEvidence]::replacement) {
            # Reuse the same alias; even identical path IDs can refer to a new panel.
            $identity.MonitorDevicePath = 'fixture:panel-B'
            if ([WindowsDesktopEvidence]::scenario -eq 'replacement-1440') { $identity.TargetId = 2 }
        }
        return @{ ActivePaths = 1; Identity = $identity }
    }
    static [void] ReplaceDisplay([int]$width) {
        [WindowsDesktopEvidence]::replacement = $true
        [WindowsDesktopEvidence]::modeWidth = $width
        [WindowsDesktopEvidence]::Trace("swap:B:$width")
    }
    static [bool] IsUserInteractive() { return $true }
    static [int] InputDesktopError() { return 0 }
    static [IntPtr] EnterPhysicalCoordinates() { return [IntPtr]1 }
    static [void] RestoreDpiContext([IntPtr]$previous) {}
    static [int] GetScale([string]$device) {
        if ($device -ne ([FixtureDisplayIdentity]::new()).DeviceName) { throw 'Scale read did not specify the display device' }
        if ([WindowsDesktopEvidence]::replaceAfterRead) { [WindowsDesktopEvidence]::ReplaceDisplay(1024) }
        return [WindowsDesktopEvidence]::scale
    }
    static [int] GetDpiForSystem() { return 96 }
    static [hashtable] GetMode([string]$device, [int]$index) {
        if ($device -ne ([FixtureDisplayIdentity]::new()).DeviceName) { throw 'Mode read did not specify the display device' }
        if ($index -gt 1 -or ($index -eq 1 -and [WindowsDesktopEvidence]::scenario -eq 'optional-mode-unavailable')) { return @{} }
        $width = switch ($index) { 0 { 1440 } 1 { 1936 } default { [WindowsDesktopEvidence]::modeWidth } }
        return @{
            Size = 220; Width = $width; Height = $(switch ($width) { 1024 { 768 } 1440 { 900 } 1936 { 1216 } })
            Frequency = 64; BitsPerPixel = 32; Position = @{ X = 0; Y = 0 }; Flags = 0
            Orientation = 0; FixedOutput = 0; PanningWidth = 0; PanningHeight = 0
        }
    }
    static [int] TestMode([string]$device, [hashtable]$mode) {
        if ($device -ne ([FixtureDisplayIdentity]::new()).DeviceName) { throw 'Mode test did not specify the display device' }
        if ([WindowsDesktopEvidence]::scenario -eq 'topology-before-write') { [WindowsDesktopEvidence]::topologyChanged = $true }
        return 0
    }
    static [int] ApplyMode([FixtureDisplayIdentity]$target, [hashtable]$mode) {
        $panel = if ([WindowsDesktopEvidence]::replacement) { 'B' } else { 'A' }
        [WindowsDesktopEvidence]::Trace("mode:${panel}:$($mode.Width)")
        if ($target.DeviceName -ne ([FixtureDisplayIdentity]::new()).DeviceName) { throw 'Mode write did not specify the display device' }
        if ($mode.Width -eq 1024) {
            if ([WindowsDesktopEvidence]::scenario -eq 'restore-api-error') { return -1 }
            if ([WindowsDesktopEvidence]::scenario -eq 'restore-mode-mismatch') { return 0 }
            if ([WindowsDesktopEvidence]::scenario -eq 'replacement-during-readback') { [WindowsDesktopEvidence]::replaceAfterRead = $true }
        }
        [WindowsDesktopEvidence]::modeWidth = $mode.Width
        return 0
    }
    static [bool] IsWindowVisible([IntPtr]$hwnd) { return $true }
    static [bool] SetForegroundWindow([IntPtr]$hwnd) { return $true }
    static [IntPtr] GetForegroundWindow() { return [IntPtr]42 }
    static [bool] OwnsSamplePoints([IntPtr]$hwnd, [hashtable]$rect) { return $true }
    static [int] GetDpiForWindow([IntPtr]$hwnd) {
        if ([WindowsDesktopEvidence]::editor -and [WindowsDesktopEvidence]::scenario -eq 'wrong-dpi') { return 120 }
        return [WindowsDesktopEvidence]::scale * 96 / 100
    }
    static [void] ResizeClient([IntPtr]$hwnd, [int]$width, [int]$height) {
        [WindowsDesktopEvidence]::clientWidth = $width
        [WindowsDesktopEvidence]::clientHeight = $height
        if ([WindowsDesktopEvidence]::editor -and [WindowsDesktopEvidence]::scenario -eq 'wrong-size') {
            [WindowsDesktopEvidence]::clientWidth--
        }
    }
    static [hashtable] ClientOnScreen([IntPtr]$hwnd) {
        $width = [WindowsDesktopEvidence]::clientWidth
        $height = [WindowsDesktopEvidence]::clientHeight
        return @{ Left = 8; Top = 8; Right = 8 + $width; Bottom = 8 + $height; Width = $width; Height = $height }
    }
    static [hashtable] Frame([IntPtr]$hwnd) {
        return @{ Width = [WindowsDesktopEvidence]::clientWidth + 16; Height = [WindowsDesktopEvidence]::clientHeight + 39 }
    }
}

# The test class stands in for P/Invoke, and the two functions below replace the
# native screen writer and Settings control normally exported from this module.
function Import-Module([string]$Name, [string]$Scope) {
    if ((Split-Path -Leaf $Name) -cne 'WindowsDesktopEvidence.psm1') { throw "Unexpected import in fixture: $Name" }
}
function Save-ClientFrame($Client, [string]$Path) {
    [WindowsDesktopEvidence]::Trace("frame:$([IO.Path]::GetFileName($Path))")
    'Fake screen bytes (test fixture, not visual evidence)' | Set-Content -LiteralPath $Path
    if ([WindowsDesktopEvidence]::editor -and $Scenario -eq 'size-drift-after-copy') {
        [WindowsDesktopEvidence]::clientWidth--
    }
    return 24
}
function Select-WindowsDesktopScale([int]$Percent, [FixtureDisplayIdentity]$Target, [scriptblock]$AssertBoundDisplay) {
    & $AssertBoundDisplay
    if ($Scenario -eq 'unbound-scale-control') { throw [System.NotSupportedException]::new('Scale control cannot be bound') }
    if ($Target.MonitorDevicePath -ne 'fixture:panel-A') { throw 'Scale selection did not specify the original display' }
    [WindowsDesktopEvidence]::Trace("scale:$Percent")
    if ($Scenario -ne 'restore-scale-mismatch') { throw 'fixture Scale combo unavailable' }
    # Simulate a switch that takes effect even though the UI throws, followed by
    # a restore selection that returns without applying its value.
    if ($Percent -eq 150) {
        [WindowsDesktopEvidence]::scale = 150
        throw 'fixture Scale selection threw after being applied'
    }
}

function Get-CimInstance([string]$ClassName) { return @{} }
function Get-Process([int]$Id) { return @{ SessionId = 2 } }
function Start-Sleep([int]$Milliseconds) {}
function Start-Process([string]$FilePath, [string]$WorkingDirectory, [string[]]$ArgumentList,
    [string]$RedirectStandardOutput, [string]$RedirectStandardError, [switch]$PassThru, [switch]$NoNewWindow) {
    $view = $ArgumentList[1 + [array]::IndexOf($ArgumentList, '--view')]
    $editor = '--open-task' -in $ArgumentList
    [WindowsDesktopEvidence]::editor = $editor
    [WindowsDesktopEvidence]::Trace("app:$([IO.Path]::GetFileName($RedirectStandardOutput))")
    "planner rendered view=$view" | Set-Content -LiteralPath $RedirectStandardOutput
    if ($editor -and $Scenario -ne 'missing-editor-marker') {
        'editor opened at startup' | Add-Content -LiteralPath $RedirectStandardOutput
    }
    New-Item -ItemType File -Path $RedirectStandardError | Out-Null
    $hwnd = if ($editor -and $Scenario -eq 'missing-window') { [IntPtr]::Zero } else { [IntPtr]42 }
    $app = [pscustomobject]@{ Id = 913; SessionId = 2; MainWindowHandle = $hwnd; HasExited = $false; ExitCode = 0 }
    $app | Add-Member ScriptMethod Refresh {}
    $app | Add-Member ScriptMethod CloseMainWindow {
        $this.HasExited = $true
        if ([WindowsDesktopEvidence]::editor -and [WindowsDesktopEvidence]::scale -eq 100) {
            switch ([WindowsDesktopEvidence]::scenario) {
                'replacement-1024' { [WindowsDesktopEvidence]::ReplaceDisplay(1024) }
                'replacement-1440' { [WindowsDesktopEvidence]::ReplaceDisplay(1440) }
            }
        }
        return $true
    }
    $app | Add-Member ScriptMethod WaitForExit { param($Timeout) return $true }
    $app | Add-Member ScriptMethod Dispose {}
    return $app
}

[WindowsDesktopEvidence]::scenario = $Scenario
[WindowsDesktopEvidence]::tracePath = "$EvidenceDir.trace"
$collector = Join-Path $PSScriptRoot '..' 'capture-windows-desktop-evidence.ps1'
& $collector -AppRepoRoot $FixtureRoot -EvidenceDir $EvidenceDir -Request150Percent
