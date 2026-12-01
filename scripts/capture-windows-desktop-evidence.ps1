[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$EvidenceDir,
    [switch]$Request150Percent,
    [string]$AppRepoRoot = (Join-Path $PSScriptRoot ".."),
    [switch]$ScheduleOnly
)

$ErrorActionPreference = "Stop"
$appRoot = (Resolve-Path $AppRepoRoot).Path
$appDir = Join-Path $appRoot "crates/kshift-windows-gpui"
$appExe = Join-Path $appDir "target/release/kshift-windows-gpui.exe"
$snapshot = Join-Path $appRoot "crates/kshift-windows/fixtures/snapshot.json"
if (Test-Path $EvidenceDir) { throw "Use a new evidence directory: $EvidenceDir" }
$outputDir = (New-Item -ItemType Directory -Path $EvidenceDir).FullName

Add-Type -Path (Join-Path $PSScriptRoot "WindowsDesktopEvidence.cs")
Add-Type -AssemblyName System.Drawing.Common

function Get-DisplaySample {
    $mode = [WindowsDesktopEvidence]::GetMode(-1)
    return [ordered]@{
        widthPx = $mode.Width; heightPx = $mode.Height; frequencyHz = $mode.Frequency
        scalePercent = [WindowsDesktopEvidence]::PrimaryScale()
        systemDpi = [WindowsDesktopEvidence]::GetDpiForSystem()
    }
}

function Set-EvidenceDisplaySize([int]$MinWidth, [int]$MinHeight) {
    $current = [WindowsDesktopEvidence]::GetMode(-1)
    if ($current.Width -ge $MinWidth -and $current.Height -ge $MinHeight) { return }
    $modes = for ($index = 0; ; $index++) {
        $mode = [WindowsDesktopEvidence]::GetMode($index)
        if (-not $mode.Size) { break }
        if ($mode.Width -ge $MinWidth -and $mode.Height -ge $MinHeight -and $mode.BitsPerPixel -eq $current.BitsPerPixel) {
            $mode
        }
    }
    foreach ($mode in ($modes | Sort-Object @{ Expression = { $_.Width * $_.Height } }, @{ Expression = { -[int]$_.Frequency } })) {
        $test = [WindowsDesktopEvidence]::TestMode($mode)
        $result = $null
        if ($test -eq 0) { $result = [WindowsDesktopEvidence]::ApplyMode($mode) }
        $evidence.displayAttempts.Add([ordered]@{
            widthPx = $mode.Width; heightPx = $mode.Height; frequencyHz = $mode.Frequency
            cdsTest = $test; changeDisplaySettings = $result
        })
        if ($null -ne $result -and $result -eq 0) {
            Start-Sleep -Milliseconds 800
            $actual = [WindowsDesktopEvidence]::GetMode(-1)
            if ($actual.Width -ge $MinWidth -and $actual.Height -ge $MinHeight) { return }
        }
    }
    $evidence.displayAttempts.Add([ordered]@{ note = "No usable display mode for minimum ${MinWidth}x${MinHeight}." })
}

# Use the same Display Settings control a user would use. If it is unavailable (e.g. Server
# images), report the failure. Never write DPI registry values or impersonate a monitor's DPI.
function Set-DesktopScale([int]$Percent) {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
    Start-Process "ms-settings:display"
    $ao = [System.Windows.Automation.AutomationElement]
    $scope = [System.Windows.Automation.TreeScope]
    $sessionId = (Get-Process -Id $PID).SessionId
    $combo = $null
    for ($attempt = 0; $attempt -lt 12 -and -not $combo; $attempt++) {
        Start-Sleep -Milliseconds 500
        $settings = @(Get-Process -Name SystemSettings -ErrorAction SilentlyContinue |
            Where-Object { $_.SessionId -eq $sessionId -and $_.MainWindowHandle -ne 0 })
        foreach ($proc in $settings) {
            $window = $ao::FromHandle($proc.MainWindowHandle)
            $condition = [System.Windows.Automation.PropertyCondition]::new(
                $ao::ControlTypeProperty, [System.Windows.Automation.ControlType]::ComboBox)
            foreach ($candidate in $window.FindAll($scope::Descendants, $condition)) {
                if ($candidate.Current.Name -match 'scale|size of text' -or $candidate.Current.AutomationId -match 'scal') {
                    $combo = $candidate
                    break
                }
            }
            if ($combo) { break }
        }
    }
    if (-not $combo) { throw "Display Settings did not expose an identifiable Scale combo box in this session" }

    $expand = $combo.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern)
    $expand.Expand()
    try {
        $itemName = [System.Windows.Automation.PropertyCondition]::new($ao::NameProperty, "${Percent}%")
        $itemType = [System.Windows.Automation.PropertyCondition]::new(
            $ao::ControlTypeProperty, [System.Windows.Automation.ControlType]::ListItem)
        $itemCondition = [System.Windows.Automation.AndCondition]::new($itemName, $itemType)
        $item = $combo.FindFirst($scope::Descendants, $itemCondition)
        if (-not $item) { $item = $window.FindFirst($scope::Descendants, $itemCondition) }
        if (-not $item) { throw "Display Settings did not expose the ${Percent}% scale option" }
        $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
    } finally {
        if ($expand.Current.ExpandCollapseState -eq "Expanded") { $expand.Collapse() }
    }

    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if ([WindowsDesktopEvidence]::PrimaryScale() -eq $Percent) { return }
        Start-Sleep -Milliseconds 500
    }
    throw "Selected ${Percent}% in Settings, but the primary monitor did not report that scale"
}

function Read-EvidenceLog([string]$Path) {
    return Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue
}

function Save-ClientFrame($Client, [string]$Path) {
    $bitmap = [System.Drawing.Bitmap]::new($Client.Width, $Client.Height)
    try {
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        try {
            $graphics.CopyFromScreen($Client.Left, $Client.Top, 0, 0, $bitmap.Size)
        } finally { $graphics.Dispose() }

        $colors = [System.Collections.Generic.HashSet[int]]::new()
        for ($y = 8; $y -lt $bitmap.Height; $y += 13) {
            for ($x = 8; $x -lt $bitmap.Width; $x += 13) {
                [void]$colors.Add($bitmap.GetPixel($x, $y).ToArgb())
            }
        }
        if ($colors.Count -lt 8) { throw "Client capture looks blank ($($colors.Count) sampled colors)" }
        $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
        return $colors.Count
    } finally { $bitmap.Dispose() }
}

function Capture-View([string]$View, [int]$TargetScale) {
    $name = "${View}-${TargetScale}pct"
    $stdout = Join-Path $outputDir "$name.log"
    $stderr = Join-Path $outputDir "$name.err.log"
    $row = [ordered]@{
        view = $View; status = "not-captured"; expectedScalePercent = $TargetScale
        stdout = "$name.log"; stderr = "$name.err.log"
    }
    $evidence.captures.Add($row)
    $app = $null
    try {
        $mode = if ($View -eq "editor") { "schedule" } else { $View }
        $appArgs = @("--snapshot", ('"{0}"' -f $snapshot), "--today", "2026-11-25")
        if (-not $ScheduleOnly) { $appArgs += @("--view", $mode) }
        if ($View -eq "editor") { $appArgs += @("--open-task", "aaaaaaaa-0000-4000-8000-000000000001") }
        $app = Start-Process -FilePath $appExe -WorkingDirectory $appDir -ArgumentList $appArgs `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru -NoNewWindow
        $row.pid = $app.Id
        $row.sessionId = $app.SessionId
        if ($app.SessionId -ne $evidence.shellSessionId) { throw "App and capture script are not in the same session" }
        $marker = if ($ScheduleOnly) { 'window opened' } else {
            'planner rendered view=' + [Globalization.CultureInfo]::InvariantCulture.TextInfo.ToTitleCase($mode)
        }
        $hwnd = [IntPtr]::Zero
        for ($attempt = 0; $attempt -lt 80; $attempt++) {
            $app.Refresh()
            if ($app.HasExited) { throw "App exited before its frame could be captured ($($app.ExitCode))" }
            $hwnd = $app.MainWindowHandle
            $renderLog = Read-EvidenceLog $stdout
            if ($hwnd -ne [IntPtr]::Zero -and [WindowsDesktopEvidence]::IsWindowVisible($hwnd) -and
                ($renderLog -match $marker) -and ($View -ne "editor" -or $renderLog -match 'editor opened at startup')) { break }
            $hwnd = [IntPtr]::Zero
            Start-Sleep -Milliseconds 250
        }
        if ($hwnd -eq [IntPtr]::Zero) { throw "No visible client window and expected render log ($marker)" }
        $row.hwnd = "0x{0:x}" -f $hwnd.ToInt64()
        $dpi = [WindowsDesktopEvidence]::GetDpiForWindow($hwnd)
        if (-not $dpi) { throw "GetDpiForWindow returned zero" }
        $display = Get-DisplaySample
        $width = [Math]::Min([int](1280 * $dpi / 96), [int]$display.widthPx - 16)
        $height = [Math]::Min([int](800 * $dpi / 96), [int]$display.heightPx - 16)
        if ($width -le 0 -or $height -le 0) { throw "No usable display size was reported" }
        [WindowsDesktopEvidence]::ResizeClient($hwnd, $width, $height)
        [void][WindowsDesktopEvidence]::SetForegroundWindow($hwnd)
        Start-Sleep -Milliseconds 900

        $client = [WindowsDesktopEvidence]::ClientOnScreen($hwnd)
        $frame = [WindowsDesktopEvidence]::Frame($hwnd)
        $display = Get-DisplaySample
        $dpi = [WindowsDesktopEvidence]::GetDpiForWindow($hwnd)
        if (-not $dpi) { throw "GetDpiForWindow returned zero after resize" }
        $row.display = $display
        $row.windowDpi = $dpi
        $row.windowScalePercent = $dpi * 100 / 96
        $row.client = [ordered]@{
            xPx = $client.Left; yPx = $client.Top; widthPx = $client.Width; heightPx = $client.Height
            widthDip = $client.Width * 96 / $dpi; heightDip = $client.Height * 96 / $dpi
        }
        $row.frame = [ordered]@{ widthPx = $frame.Width; heightPx = $frame.Height }
        $row.foreground = [WindowsDesktopEvidence]::GetForegroundWindow() -eq $hwnd
        if ($row.windowScalePercent -ne $TargetScale -or $display.scalePercent -ne $TargetScale) {
            throw "Window and monitor did not both report the expected ${TargetScale}% scale"
        }
        $row.layout1280x800 = $row.client.widthDip -eq 1280 -and $row.client.heightDip -eq 800
        if ($client.Left -lt 0 -or $client.Top -lt 0 -or $client.Right -gt $display.widthPx -or $client.Bottom -gt $display.heightPx) {
            throw "Client does not fit on the physical display"
        }
        if (-not $row.foreground -or -not [WindowsDesktopEvidence]::OwnsSamplePoints($hwnd, $client)) {
            throw "Client is not foreground or sampled points are obscured; no desktop image saved"
        }
        $png = "$name.png"
        $row.sampledColors = Save-ClientFrame $client (Join-Path $outputDir $png)
        $row.png = $png
        $row.status = "captured"
    } catch {
        $row.error = $_.Exception.Message
        Write-Warning "${name}: $($row.error)"
    } finally {
        if ($app) {
            if (-not $app.HasExited) {
                if (-not $app.CloseMainWindow() -or -not $app.WaitForExit(3000)) { $app.Kill(); $app.WaitForExit() }
            }
            $row.exitCode = $app.ExitCode
            $app.Dispose()
        }
    }
}

$os = Get-CimInstance Win32_OperatingSystem
$machine = Get-CimInstance Win32_ComputerSystem
$evidence = [ordered]@{
    capturedAtUtc = [DateTime]::UtcNow.ToString("o")
    commit = (git -C $appRoot rev-parse HEAD).Trim()
    captureScriptCommit = (git -C $PSScriptRoot rev-parse HEAD).Trim()
    appSha256 = (Get-FileHash $appExe -Algorithm SHA256).Hash.ToLowerInvariant()
    snapshotSha256 = (Get-FileHash $snapshot -Algorithm SHA256).Hash.ToLowerInvariant()
    os = [ordered]@{ caption = $os.Caption; version = $os.Version; build = $os.BuildNumber; architecture = $os.OSArchitecture }
    machine = [ordered]@{ manufacturer = $machine.Manufacturer; model = $machine.Model; hypervisorPresent = $machine.HypervisorPresent }
    runner = [ordered]@{ environment = $env:RUNNER_ENVIRONMENT; os = $env:RUNNER_OS; arch = $env:RUNNER_ARCH; imageOS = $env:ImageOS; imageVersion = $env:ImageVersion }
    actions = [ordered]@{ runId = $env:GITHUB_RUN_ID; attempt = $env:GITHUB_RUN_ATTEMPT; ref = $env:GITHUB_REF; sha = $env:GITHUB_SHA }
    shellSessionId = (Get-Process -Id $PID).SessionId
    userInteractive = [Environment]::UserInteractive
    inputDesktopWin32Error = [WindowsDesktopEvidence]::InputDesktopError()
    captureMethod = "GDI CopyFromScreen of the visible client area (physical coordinates, Per-Monitor V2 capture thread)"
    displayAttempts = [Collections.Generic.List[object]]::new()
    captures = [Collections.Generic.List[object]]::new()
}

$views = if ($ScheduleOnly) { @("schedule", "editor") } else { @("schedule", "board", "calendar", "table", "editor") }
$originalMode = [WindowsDesktopEvidence]::GetMode(-1)
$priorDpiContext = [IntPtr]::Zero
$priorSmokeSeconds = $env:KSHIFT_SMOKE_SECONDS
$priorSmokeEdit = $env:KSHIFT_SMOKE_EDIT
try {
    if (-not $evidence.userInteractive -or $evidence.shellSessionId -eq 0 -or $evidence.inputDesktopWin32Error -ne 0) {
        throw "The script is not running on an accessible interactive Windows desktop"
    }
    $priorDpiContext = [WindowsDesktopEvidence]::EnterPhysicalCoordinates()
    $evidence.initialDisplay = Get-DisplaySample
    $initialScale = $evidence.initialDisplay.scalePercent
    $env:KSHIFT_SMOKE_SECONDS = "120" # watchdog only; capture normally closes the process first
    $env:KSHIFT_SMOKE_EDIT = "0"
    Set-EvidenceDisplaySize ([int](1280 * $initialScale / 100) + 16) ([int](800 * $initialScale / 100) + 16)
    foreach ($view in $views) { Capture-View $view $initialScale }

    if ($initialScale -eq 150) {
        $evidence.scaleAttempt = "Already at 150% on entry; no change requested."
    } elseif ($Request150Percent) {
        try {
            Set-EvidenceDisplaySize 1936 1216
            Set-DesktopScale 150
            $evidence.scaleAttempt = "150% selected in Windows Display Settings and observed on the primary monitor."
        } catch {
            $evidence.scaleAttempt = $_.Exception.Message
            Write-Warning "150% setting attempt: $($evidence.scaleAttempt)"
        }
        if ([WindowsDesktopEvidence]::PrimaryScale() -eq 150) {
            foreach ($view in $views) { Capture-View $view 150 }
        }
    } else {
        $evidence.scaleAttempt = "150% not requested; captures use the configured system scale."
    }
} catch {
    $evidence.error = $_.Exception.Message
    Write-Warning $evidence.error
} finally {
    $env:KSHIFT_SMOKE_SECONDS = $priorSmokeSeconds
    $env:KSHIFT_SMOKE_EDIT = $priorSmokeEdit
    if ($evidence.initialDisplay) {
        try {
            $evidence.finalDisplayBeforeRestore = Get-DisplaySample
            if ($evidence.finalDisplayBeforeRestore.scalePercent -ne $initialScale) {
                Set-DesktopScale $initialScale
            }
        } catch { $evidence.scaleRestoreError = $_.Exception.Message }
        if ($originalMode.Size) {
            $currentMode = [WindowsDesktopEvidence]::GetMode(-1)
            if ($currentMode.Width -ne $originalMode.Width -or $currentMode.Height -ne $originalMode.Height -or
                $currentMode.Frequency -ne $originalMode.Frequency) {
                $evidence.restoreDisplayMode = [WindowsDesktopEvidence]::ApplyMode($originalMode)
            }
        }
        try { $evidence.restoredDisplay = Get-DisplaySample } catch { $evidence.displayRestoreError = $_.Exception.Message }
    }
    $evidence | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $outputDir "environment.json") -Encoding utf8
    Get-ChildItem -LiteralPath $outputDir -File | Sort-Object Name | ForEach-Object {
        "{0}  {1}" -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(), $_.Name
    } | Set-Content -LiteralPath (Join-Path $outputDir "SHA256SUMS") -Encoding utf8
    if ($priorDpiContext -ne [IntPtr]::Zero) { [WindowsDesktopEvidence]::RestoreDpiContext($priorDpiContext) }
}

$mandatoryViews = if ($ScheduleOnly) { @("schedule") } else { @("schedule", "board", "calendar", "table") }
$missing = @($mandatoryViews | Where-Object {
    $view = $_
    -not ($evidence.captures | Where-Object { $_.view -eq $view -and $_.status -eq "captured" })
})
if ($missing.Count) { throw "Desktop capture missing: $($missing -join ', '); see environment.json and app logs" }
foreach ($view in $mandatoryViews) {
    $captured = $evidence.captures | Where-Object { $_.view -eq $view -and $_.status -eq "captured" }
    if (-not ($captured | Where-Object layout1280x800)) { Write-Warning "${view}: 1280x800 layout was not captured" }
    if ($Request150Percent -and -not ($captured | Where-Object windowScalePercent -eq 150)) {
        Write-Warning "${view}: 150% scaling was not captured. CI capture is not UI-WIN-005 acceptance."
    }
}
