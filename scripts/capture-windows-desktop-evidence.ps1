[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$EvidenceDir,
    [switch]$Request150Percent,
    [string]$AppRepoRoot = (Join-Path $PSScriptRoot "..")
)

$ErrorActionPreference = "Stop"
$appRoot = (Resolve-Path $AppRepoRoot).Path
$appDir = Join-Path $appRoot "crates/kshift-windows-gpui"
$appExe = Join-Path $appDir "target/release/kshift-windows-gpui.exe"
$snapshot = Join-Path $appRoot "crates/kshift-windows/fixtures/snapshot.json"
if (Test-Path $EvidenceDir) { throw "Use a new evidence directory: $EvidenceDir" }
$outputDir = (New-Item -ItemType Directory -Path $EvidenceDir).FullName

Import-Module (Join-Path $PSScriptRoot "WindowsDesktopEvidence.psm1") -Scope Local

function Get-CaptureViews {
    "schedule", "board", "calendar", "table", "editor"
}

function Get-DisplayModeSample($Mode) {
    if (-not $Mode.Size) { throw "Could not read the current display mode" }
    return [ordered]@{
        widthPx = $Mode.Width; heightPx = $Mode.Height; frequencyHz = $Mode.Frequency
        bitsPerPixel = $Mode.BitsPerPixel; xPx = $Mode.Position.X; yPx = $Mode.Position.Y
        orientation = $Mode.Orientation; fixedOutput = $Mode.FixedOutput; flags = $Mode.Flags
        panningWidthPx = $Mode.PanningWidth; panningHeightPx = $Mode.PanningHeight
    }
}

function Get-DisplaySample($Mode = $null) {
    Assert-BoundDisplay
    $identity = $evidence.boundDisplay
    if ($null -eq $Mode) { $Mode = [WindowsDesktopEvidence]::GetMode($identity.DeviceName, -1) }
    $sample = Get-DisplayModeSample $Mode
    $sample.scalePercent = [WindowsDesktopEvidence]::GetScale($identity.DeviceName)
    if ($sample.scalePercent -le 0) { throw "Could not read the bound display scale" }
    $sample.systemDpi = [WindowsDesktopEvidence]::GetDpiForSystem()
    Assert-BoundDisplay # Do not associate the sample with A if B took over during the read.
    $sample.displayIdentity = $identity
    return $sample
}

function Compare-DisplaySample($Expected, $Actual) {
    foreach ($field in $Expected.Keys) {
        if ($field -in @("systemDpi", "displayIdentity")) { continue } # Informational DPI; identity is independently enforced.
        if ($Actual[$field] -ne $Expected[$field]) {
            "${field}: expected $($Expected[$field]), read $($Actual[$field])"
        }
    }
}

function Read-SingleDisplay {
    $evidence.displayTopology.logicalMonitors = [WindowsDesktopEvidence]::LogicalMonitorCount()
    $evidence.displayTopology.activePaths = $null
    $evidence.displayTopology.observedDisplay = $null
    $topology = [WindowsDesktopEvidence]::GetDisplayTopology()
    $evidence.displayTopology.activePaths = $topology.ActivePaths
    $evidence.displayTopology.observedDisplay = $topology.Identity
    $logical = $evidence.displayTopology.logicalMonitors
    $paths = $topology.ActivePaths
    if ($logical -ne 1 -or $paths -ne 1) {
        throw "Desktop capture requires exactly one active display (found $logical logical monitors, $paths active display paths); disable extra displays before retrying."
    }
    if (-not $topology.Identity) { throw "Could not identify the sole active display (GDI device name and monitor device path required)" }
    return $topology.Identity
}

function Assert-BoundDisplay {
    if ($evidence.displaySafetyError) { throw $evidence.displaySafetyError }
    try {
        $observed = Read-SingleDisplay
        if (-not $evidence.boundDisplay.Matches($observed)) {
            throw "Active display identity changed; refusing to use or restore the replacement display"
        }
    } catch {
        # Once the original target has been lost or the topology is unsafe/unknown,
        # don't resume display writes even if it appears to return later in this run.
        $evidence.displaySafetyError = $_.Exception.Message
        throw
    }
}

function Set-BoundDisplayMode($Mode) {
    Assert-BoundDisplay
    try { return [WindowsDesktopEvidence]::ApplyMode($evidence.boundDisplay, $Mode) } catch {
        $evidence.displaySafetyError = $_.Exception.Message
        throw
    }
}

function Set-EvidenceDisplaySize([int]$MinWidth, [int]$MinHeight) {
    $current = Get-DisplaySample
    if ($current.widthPx -ge $MinWidth -and $current.heightPx -ge $MinHeight) { return $true }
    $device = $evidence.boundDisplay.DeviceName
    $modes = for ($index = 0; ; $index++) {
        $mode = [WindowsDesktopEvidence]::GetMode($device, $index)
        if (-not $mode.Size) { break }
        if ($mode.Width -ge $MinWidth -and $mode.Height -ge $MinHeight -and $mode.BitsPerPixel -eq $current.bitsPerPixel) {
            $mode
        }
    }
    Assert-BoundDisplay
    foreach ($mode in ($modes | Sort-Object @{ Expression = { $_.Width * $_.Height } }, @{ Expression = { -[int]$_.Frequency } })) {
        $test = [WindowsDesktopEvidence]::TestMode($device, $mode)
        $result = $null
        if ($test -eq 0) { $result = Set-BoundDisplayMode $mode }
        $evidence.displayAttempts.Add([ordered]@{
            widthPx = $mode.Width; heightPx = $mode.Height; frequencyHz = $mode.Frequency
            cdsTest = $test; changeDisplaySettings = $result
        })
        if ($null -ne $result -and $result -eq 0) {
            Start-Sleep -Milliseconds 800
            $actual = Get-DisplaySample
            if ($actual.widthPx -ge $MinWidth -and $actual.heightPx -ge $MinHeight) { return $true }
        }
    }
    $evidence.displayAttempts.Add([ordered]@{ note = "No usable display mode for minimum ${MinWidth}x${MinHeight}." })
    return $false
}

function Set-DesktopScale([int]$Percent) {
    if ((Get-DisplaySample).scalePercent -eq $Percent) { return }
    # A missing optional mode/control is not itself fatal. Refusing an unbound
    # scale control is: even on a one-path desktop the Settings UI can be stale.
    try {
        Select-WindowsDesktopScale $Percent $evidence.boundDisplay { Assert-BoundDisplay }
    } catch [System.NotSupportedException] {
        $evidence.scaleWriteRefused = $_.Exception.Message
        throw
    }
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if ((Get-DisplaySample).scalePercent -eq $Percent) { return }
        Start-Sleep -Milliseconds 500
    }
    throw "Selected ${Percent}% in Settings, but the bound monitor did not report that scale"
}

function Read-EvidenceLog([string]$Path) {
    return Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue
}

function Assert-FrameGeometry($Row, [ValidateSet(96,144)] [int]$TargetDpi) {
    $expectedWidth = 1280 * $TargetDpi / 96
    $expectedHeight = 800 * $TargetDpi / 96
    $expectedScale = $TargetDpi * 100 / 96
    if ($Row.windowDpi -ne $TargetDpi -or $Row.display.scalePercent -ne $expectedScale -or
        $Row.client.widthDip -ne 1280 -or $Row.client.heightDip -ne 800 -or
        $Row.client.widthPx -ne $expectedWidth -or $Row.client.heightPx -ne $expectedHeight) {
        throw "Expected ${expectedScale}%, $TargetDpi DPI and 1280x800 DIPs (${expectedWidth}x${expectedHeight} px); got monitor scale $($Row.display.scalePercent)%, window DPI $($Row.windowDpi) and $($Row.client.widthDip)x$($Row.client.heightDip) DIPs ($($Row.client.widthPx)x$($Row.client.heightPx) px)"
    }
}

function Measure-ClientFrame([IntPtr]$Hwnd, $Row) {
    Assert-BoundDisplay
    if (-not [WindowsDesktopEvidence]::IsWindowVisible($Hwnd)) { throw "App window is no longer visible" }
    $client = [WindowsDesktopEvidence]::ClientOnScreen($Hwnd)
    $frame = [WindowsDesktopEvidence]::Frame($Hwnd)
    $Row.display = Get-DisplaySample
    $dpi = [WindowsDesktopEvidence]::GetDpiForWindow($Hwnd)
    if (-not $dpi) { throw "GetDpiForWindow returned zero" }
    $Row.windowDpi = $dpi
    $Row.windowScalePercent = $dpi * 100 / 96
    $Row.client = [ordered]@{
        xPx = $client.Left; yPx = $client.Top; widthPx = $client.Width; heightPx = $client.Height
        widthDip = $client.Width * 96 / $dpi; heightDip = $client.Height * 96 / $dpi
    }
    $Row.frame = [ordered]@{ widthPx = $frame.Width; heightPx = $frame.Height }
    $Row.foreground = [WindowsDesktopEvidence]::GetForegroundWindow() -eq $Hwnd
    if ($client.Left -lt 0 -or $client.Top -lt 0 -or $client.Right -gt $Row.display.widthPx -or $client.Bottom -gt $Row.display.heightPx) {
        throw "Client does not fit on the physical display"
    }
    if (-not $Row.foreground -or -not [WindowsDesktopEvidence]::OwnsSamplePoints($Hwnd, $client)) {
        throw "Client is not foreground or sampled points are obscured; no desktop image saved"
    }
    return $client
}

function Capture-View([string]$View, [ValidateSet(96,144)] [int]$TargetDpi) {
    $targetScale = $TargetDpi * 100 / 96
    $name = "${View}-${targetScale}pct"
    $stdout = Join-Path $outputDir "$name.log"
    $stderr = Join-Path $outputDir "$name.err.log"
    $pending = Join-Path $outputDir "$name.partial"
    $row = [ordered]@{
        view = $View; status = "not-captured"; expectedScalePercent = $targetScale
        stdout = "$name.log"; stderr = "$name.err.log"
    }
    $evidence.captures.Add($row)
    $app = $null
    try {
        Assert-BoundDisplay
        $mode = if ($View -eq "editor") { "schedule" } else { $View }
        $appArgs = @("--snapshot", ('"{0}"' -f $snapshot), "--today", "2026-11-25", "--view", $mode)
        if ($View -eq "editor") { $appArgs += @("--open-task", "aaaaaaaa-0000-4000-8000-000000000001") }
        $app = Start-Process -FilePath $appExe -WorkingDirectory $appDir -ArgumentList $appArgs `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru -NoNewWindow
        $row.pid = $app.Id
        $row.sessionId = $app.SessionId
        if ($app.SessionId -ne $evidence.shellSessionId) { throw "App and capture script are not in the same session" }
        $marker = 'planner rendered view=' + [Globalization.CultureInfo]::InvariantCulture.TextInfo.ToTitleCase($mode)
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
        [WindowsDesktopEvidence]::ResizeClient($hwnd, (1280 * $TargetDpi / 96), (800 * $TargetDpi / 96))
        [void][WindowsDesktopEvidence]::SetForegroundWindow($hwnd)
        Start-Sleep -Milliseconds 900

        $client = Measure-ClientFrame $hwnd $row
        Assert-FrameGeometry $row $TargetDpi
        $row.sampledColors = Save-ClientFrame $client $pending
        # Check again after CopyFromScreen so a resize/scale/foreground change cannot be credited.
        $after = [ordered]@{}
        $afterClient = Measure-ClientFrame $hwnd $after
        Assert-FrameGeometry $after $TargetDpi
        if ($afterClient.Left -ne $client.Left -or $afterClient.Top -ne $client.Top) {
            throw "Client moved during the desktop capture"
        }
        $row.layout1280x800 = $true

        $app.Refresh()
        if ($app.HasExited) { throw "App exited before the collector requested closure ($($app.ExitCode))" }
        if (-not $app.CloseMainWindow() -or -not $app.WaitForExit(3000)) {
            throw "App did not exit normally after CloseMainWindow"
        }
        $row.exitCode = $app.ExitCode
        if ($row.exitCode -ne 0) { throw "App reported exit code $($row.exitCode)" }

        $png = "$name.png"
        Move-Item -LiteralPath $pending -Destination (Join-Path $outputDir $png)
        $row.png = $png
        $row.status = "captured"
    } catch {
        $row.error = $_.Exception.Message
        Write-Warning "${name}: $($row.error)"
    } finally {
        if ($app) {
            try {
                if (-not $app.HasExited -and (-not $app.CloseMainWindow() -or -not $app.WaitForExit(3000))) {
                    $row.forcedTermination = $true
                    $app.Kill()
                    if (-not $app.WaitForExit(3000)) { throw "App still running after termination request" }
                }
                $row.exitCode = $app.ExitCode
            } catch {
                $row.processCleanupError = $_.Exception.Message
                $evidence.error = "Could not clean up ${name}: $($row.processCleanupError)"
            } finally { $app.Dispose() }
        }
        if (Test-Path -LiteralPath $pending) { Remove-Item -LiteralPath $pending }
    }
}

function Get-MissingCaptureViews($Captures, [ValidateSet(96,144)] [int]$TargetDpi, [string]$Directory) {
    $scale = $TargetDpi * 100 / 96
    foreach ($view in (Get-CaptureViews)) {
        $png = "${view}-${scale}pct.png"
        $rows = @($Captures | Where-Object { $_.view -eq $view -and $_.expectedScalePercent -eq $scale })
        if ($rows.Count -ne 1 -or $rows[0].status -ne "captured" -or -not $rows[0].foreground -or
            $null -eq $rows[0].exitCode -or $rows[0].exitCode -ne 0 -or $rows[0].forcedTermination -or
            $rows[0].processCleanupError -or $rows[0].png -cne $png -or
            -not (Test-Path -LiteralPath (Join-Path $Directory $png) -PathType Leaf)) {
            $view
            continue
        }
        try { Assert-FrameGeometry $rows[0] $TargetDpi } catch { $view }
    }
}

function Restore-DesktopDisplay($OriginalMode, $Evidence) {
    $restoration = $Evidence.displayRestoration
    # Refuse to write or verify if the original target disappeared or became ambiguous.
    try { Assert-BoundDisplay } catch {
        $restoration.errors.Add("Restore topology: $($_.Exception.Message)")
        $restoration.status = "failed"
        return
    }
    try { $Evidence.finalDisplayBeforeRestore = Get-DisplaySample } catch {
        $restoration.beforeReadError = $_.Exception.Message
    }
    try {
        $expectedMode = Get-DisplayModeSample $OriginalMode
        $currentMode = Get-DisplaySample
        if (@(Compare-DisplaySample $expectedMode $currentMode).Count) {
            $result = Set-BoundDisplayMode $OriginalMode
            $Evidence.restoreDisplayMode = $result
            if ($result -ne 0) { throw "ChangeDisplaySettingsEx returned $result" }
            Start-Sleep -Milliseconds 800
        }
    } catch { $restoration.errors.Add("Mode restore: $($_.Exception.Message)") }
    try {
        $initialScale = $Evidence.initialDisplay.scalePercent
        Set-DesktopScale $initialScale
    } catch { $restoration.errors.Add("Scale restore: $($_.Exception.Message)") }
    try {
        $Evidence.restoredDisplay = Get-DisplaySample
        foreach ($difference in (Compare-DisplaySample $Evidence.initialDisplay $Evidence.restoredDisplay)) {
            $restoration.errors.Add("Restore readback mismatch: $difference")
        }
    } catch { $restoration.errors.Add("Restore readback: $($_.Exception.Message)") }
    $restoration.status = if ($restoration.errors.Count) { "failed" } else { "verified" }
}

function Complete-Evidence($Evidence, [string]$Directory) {
    $Evidence | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $Directory "environment.json") -Encoding utf8
    Get-ChildItem -LiteralPath $Directory -File | Sort-Object Name | ForEach-Object {
        "{0}  {1}" -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(), $_.Name
    } | Set-Content -LiteralPath (Join-Path $Directory "SHA256SUMS") -Encoding utf8

    $failures = @(
        if ($Evidence.error) { $Evidence.error }
        if ($Evidence.scaleWriteRefused) { $Evidence.scaleWriteRefused }
        if ($Evidence.baseline.status -ne "captured") { "Missing qualified 100% frames: $($Evidence.baseline.missing -join ', ')" }
        if ($Evidence.displayRestoration.status -ne "verified") {
            "Desktop restoration $($Evidence.displayRestoration.status): $($Evidence.displayRestoration.errors -join '; ')"
        }
    )
    if ($failures.Count) { throw "$($failures -join ' | '); see environment.json and app logs in $Directory" }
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
    userInteractive = [WindowsDesktopEvidence]::IsUserInteractive()
    inputDesktopWin32Error = [WindowsDesktopEvidence]::InputDesktopError()
    captureMethod = "GDI CopyFromScreen of the visible client area (physical coordinates, Per-Monitor V2 capture thread)"
    displayTopology = [ordered]@{ logicalMonitors = $null; activePaths = $null }
    displayAttempts = [Collections.Generic.List[object]]::new()
    captures = [Collections.Generic.List[object]]::new()
    displayRestoration = [ordered]@{ status = "not-attempted"; errors = [Collections.Generic.List[string]]::new() }
    optional150 = [ordered]@{
        status = if ($Request150Percent) { "not-obtained" } else { "not-requested" }
        missing = if ($Request150Percent) { @(Get-CaptureViews) } else { @() }
    }
}

$originalMode = $null
$priorDpiContext = [IntPtr]::Zero
$priorSmokeSeconds = $env:KSHIFT_SMOKE_SECONDS
$priorSmokeEdit = $env:KSHIFT_SMOKE_EDIT
try {
    if (-not $evidence.userInteractive -or $evidence.shellSessionId -eq 0 -or $evidence.inputDesktopWin32Error -ne 0) {
        throw "The script is not running on an accessible interactive Windows desktop"
    }
    $priorDpiContext = [WindowsDesktopEvidence]::EnterPhysicalCoordinates()
    $evidence.boundDisplay = Read-SingleDisplay
    Assert-BoundDisplay
    $originalMode = [WindowsDesktopEvidence]::GetMode($evidence.boundDisplay.DeviceName, -1)
    $evidence.initialDisplay = Get-DisplaySample $originalMode
    $env:KSHIFT_SMOKE_SECONDS = "120" # watchdog only; capture normally closes the process first
    $env:KSHIFT_SMOKE_EDIT = "0"
    Set-DesktopScale 100
    [void](Set-EvidenceDisplaySize 1296 816)
    foreach ($view in (Get-CaptureViews)) {
        Capture-View $view 96
        if ($evidence.error) { throw $evidence.error }
    }

    if ($Request150Percent) {
        if (@(Get-MissingCaptureViews $evidence.captures 96 $outputDir).Count) {
            $evidence.optional150.note = "150% not attempted because the mandatory baseline is incomplete."
        } else {
            try {
                if (-not (Set-EvidenceDisplaySize 1936 1216)) {
                    throw "No usable display mode for minimum 1936x1216; not changing scale."
                }
                Set-DesktopScale 150
                foreach ($view in (Get-CaptureViews)) {
                    Capture-View $view 144
                    if ($evidence.error) { throw $evidence.error }
                }
            } catch { $evidence.optional150.note = $_.Exception.Message }
            $evidence.optional150.missing = @(Get-MissingCaptureViews $evidence.captures 144 $outputDir)
            if ($evidence.optional150.missing.Count -eq 0) { $evidence.optional150.status = "captured" }
        }
    }
} catch {
    $evidence.error = $_.Exception.Message
} finally {
    $env:KSHIFT_SMOKE_SECONDS = $priorSmokeSeconds
    $env:KSHIFT_SMOKE_EDIT = $priorSmokeEdit
    if ($evidence.initialDisplay) { Restore-DesktopDisplay $originalMode $evidence }
    if ($priorDpiContext -ne [IntPtr]::Zero) {
        try { [WindowsDesktopEvidence]::RestoreDpiContext($priorDpiContext) } catch {
            $evidence.displayRestoration.errors.Add("DPI context restore: $($_.Exception.Message)")
            $evidence.displayRestoration.status = "failed"
        }
    }
}
$missingBaseline = @(Get-MissingCaptureViews $evidence.captures 96 $outputDir)
$evidence.baseline = [ordered]@{
    status = if ($missingBaseline.Count) { "failed" } else { "captured" }
    missing = $missingBaseline
}
if ($Request150Percent -and $evidence.optional150.status -ne "captured") {
    if (-not $evidence.optional150.note) { $evidence.optional150.note = "Not all frames qualified at 144 DPI and 1280x800 DIPs." }
    Write-Warning "150% evidence not obtained: $($evidence.optional150.note) Missing: $($evidence.optional150.missing -join ', ')."
}
Complete-Evidence $evidence $outputDir
