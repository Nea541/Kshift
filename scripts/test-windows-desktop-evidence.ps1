# Runs without an interactive desktop. Load only the collector's functions, not its entry point.
$ErrorActionPreference = 'Stop'
$parseErrors = $null
$collector = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot 'capture-windows-desktop-evidence.ps1'), [ref]$null, [ref]$parseErrors)
if ($parseErrors) { throw ($parseErrors -join "`n") }
foreach ($definition in $collector.EndBlock.Statements) {
    if ($definition -is [Management.Automation.Language.FunctionDefinitionAst]) {
        . ([scriptblock]::Create($definition.Extent.Text))
    }
}

# Stub only the Windows display boundary; exercise actual restore and finalization logic.
class WindowsDesktopEvidence {
    static [hashtable]$mode
    static [int]$scale = 100
    static [int]$applyResult = 0
    static [bool]$applyChangesMode = $true
    static [hashtable] GetMode([int]$index) { return [WindowsDesktopEvidence]::mode }
    static [int] ApplyMode([hashtable]$mode) {
        if ([WindowsDesktopEvidence]::applyChangesMode) { [WindowsDesktopEvidence]::mode = $mode }
        return [WindowsDesktopEvidence]::applyResult
    }
    static [int] PrimaryScale() { return [WindowsDesktopEvidence]::scale }
    static [int] GetDpiForSystem() { return 96 }
}
function Set-DesktopScale([int]$Percent) { [WindowsDesktopEvidence]::scale = $Percent }

function Assert-Equals($Expected, $Actual, [string]$Description) {
    if ($Actual -cne $Expected) { throw "${Description}: expected <$Expected>, got <$Actual>" }
}

function New-FrameRow([string]$View, [int]$Dpi) {
    $scale = $Dpi * 100 / 96
    return [ordered]@{
        view = $View; status = 'captured'; expectedScalePercent = $scale; exitCode = 0; foreground = $true
        png = "${View}-${scale}pct.png"; windowDpi = $Dpi; display = @{ scalePercent = $scale }
        client = @{ widthDip = 1280; heightDip = 800; widthPx = 1280 * $Dpi / 96; heightPx = 800 * $Dpi / 96 }
    }
}

function Assert-CompletionFails($Evidence, [string]$ExpectedError, [string]$Directory) {
    $failure = $null
    try { Complete-Evidence $Evidence $Directory } catch { $failure = $_.Exception.Message }
    if ($failure -notlike "*$ExpectedError*") { throw "Unexpected completion failure: <$failure>" }
    $reportPath = Join-Path $Directory 'environment.json'
    $written = Get-Content -Raw -LiteralPath $reportPath | ConvertFrom-Json
    Assert-Equals $Evidence.displayRestoration.status $written.displayRestoration.status 'Failure report persisted'
    $digest = (Get-FileHash -LiteralPath $reportPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ("$digest  environment.json" -cnotin (Get-Content -LiteralPath (Join-Path $Directory 'SHA256SUMS'))) {
        throw 'Failure report was not hashed before the collector failed'
    }
}

$root = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) (New-Guid).Guid)).FullName
try {
    $views = @('schedule', 'board', 'calendar', 'table', 'editor')
    Assert-Equals ($views -join ',') ((Get-CaptureViews) -join ',') 'Exact required views'
    $sets = @{}
    foreach ($dpi in @(96,144)) {
        $sets[$dpi] = @(foreach ($view in $views) {
            $row = New-FrameRow $view $dpi
            # The gate checks publication; bitmap geometry is checked by the real collector around CopyFromScreen.
            New-Item -ItemType File -Path (Join-Path $root $row.png) | Out-Null
            $row
        })
        Assert-Equals 0 @(Get-MissingCaptureViews $sets[$dpi] $dpi $root).Count "Qualified set at $dpi DPI"
    }
    foreach ($view in $views) {
        $remaining = @($sets[96] | Where-Object view -ne $view)
        Assert-Equals $view ((Get-MissingCaptureViews ($remaining + $sets[144]) 96 $root) -join ',') "Missing baseline $view cannot be replaced by its 150% counterpart"
    }
    foreach ($dpi in @(96,144)) {
        foreach ($testCase in @('DPI', 'scale', 'physical width', 'physical height', 'logical width', 'logical height',
            'process exit', 'missing exit', 'forced termination', 'no window', 'not captured', 'missing PNG')) {
            $row = New-FrameRow 'editor' $dpi
            switch ($testCase) {
                'DPI' { $row.windowDpi = 120 }
                'scale' { $row.display.scalePercent = 125 }
                'physical width' { $row.client.widthPx-- }
                'physical height' { $row.client.heightPx-- }
                'logical width' { $row.client.widthDip-- }
                'logical height' { $row.client.heightDip-- }
                'process exit' { $row.exitCode = 1 }
                'missing exit' { $row.Remove('exitCode') }
                'forced termination' { $row.forcedTermination = $true }
                'no window' { $row.foreground = $false }
                'not captured' { $row.status = 'not-captured' }
                'missing PNG' { Remove-Item -LiteralPath (Join-Path $root $row.png) }
            }
            $rows = @($sets[$dpi] | Where-Object view -ne 'editor') + @($row)
            Assert-Equals 'editor' ((Get-MissingCaptureViews $rows $dpi $root) -join ',') "Reject $testCase at $dpi DPI"
        }
    }

    $original = @{ Size = 220; Width = 1024; Height = 768; Frequency = 64; BitsPerPixel = 32; Position = @{ X = 0; Y = 0 }; Orientation = 0; FixedOutput = 0; Flags = 0; PanningWidth = 0; PanningHeight = 0 }
    foreach ($scenario in @('restored', 'API failure', 'mode mismatch', 'scale mismatch')) {
        $evidence = [ordered]@{
            initialDisplay = Get-DisplaySample $original
            displayRestoration = [ordered]@{ status = 'not-attempted'; errors = [Collections.Generic.List[string]]::new() }
            baseline = @{ status = 'captured'; missing = @() }
            optional150 = @{ status = 'not-obtained' }
        }
        $directory = (New-Item -ItemType Directory -Path (Join-Path $root $scenario)).FullName
        [WindowsDesktopEvidence]::mode = $original.Clone()
        [WindowsDesktopEvidence]::mode.Width = 1440
        [WindowsDesktopEvidence]::scale = 150
        [WindowsDesktopEvidence]::applyResult = if ($scenario -eq 'API failure') { -1 } else { 0 }
        [WindowsDesktopEvidence]::applyChangesMode = $scenario -ne 'mode mismatch'
        if ($scenario -eq 'scale mismatch') { function Set-DesktopScale([int]$Percent) {} }
        Restore-DesktopDisplay $original $evidence
        switch ($scenario) {
            'restored' {
                Assert-Equals 'verified' $evidence.displayRestoration.status 'Matched mode and scale readback'
                Complete-Evidence $evidence $directory # Missing optional 150% frames are not fatal.
            }
            'API failure' { Assert-CompletionFails $evidence 'ChangeDisplaySettings returned -1' $directory }
            'mode mismatch' { Assert-CompletionFails $evidence 'readback mismatch: widthPx' $directory }
            'scale mismatch' { Assert-CompletionFails $evidence 'readback mismatch: scalePercent' $directory }
        }
    }
    $missingDirectory = (New-Item -ItemType Directory -Path (Join-Path $root 'baseline failure')).FullName
    Assert-CompletionFails @{ baseline = @{ status = 'failed'; missing = @('editor') }; displayRestoration = @{ status = 'verified'; errors = @() } } `
        'Missing qualified 100% frames: editor' $missingDirectory
    Write-Host 'Desktop evidence gate tests passed.'
} finally {
    Remove-Item -LiteralPath $root -Recurse
}
