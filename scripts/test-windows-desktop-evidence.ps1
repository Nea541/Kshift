# Run the actual collector entry point in a new pwsh process for each desktop
# scenario. The fixture substitutes only the OS, app process and image writer.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

function Assert-Equals($Expected, $Actual, [string]$Description) {
    if ($Actual -cne $Expected) { throw "${Description}: expected <$Expected>, got <$Actual>" }
}

$root = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) (New-Guid).Guid)).FullName
try {
    $appRoot = New-Item -ItemType Directory -Path (Join-Path $root 'fixture-app')
    # Only the file hashes are collected; the fake app is never executed.
    foreach ($file in @('crates/kshift-windows-gpui/target/release/kshift-windows-gpui.exe', 'crates/kshift-windows/fixtures/snapshot.json')) {
        New-Item -ItemType File -Path (Join-Path $appRoot.FullName $file) -Force | Out-Null
    }
    # Give git rev-parse a local fixture HEAD with no dependence on Git hooks or user identity.
    $noHooks = New-Item -ItemType Directory -Path (Join-Path $root 'no-hooks')
    git -C $appRoot.FullName init --quiet
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize fixture Git repository' }
    git -C $appRoot.FullName -c user.name=Fixture -c user.email=fixture@example.invalid `
        -c commit.gpgsign=false -c "core.hooksPath=$($noHooks.FullName)" commit --allow-empty --quiet -m 'Fixture HEAD'
    if ($LASTEXITCODE -ne 0) { throw 'Could not prepare fixture Git HEAD' }

    $windowsFixture = Join-Path $PSScriptRoot 'tests' 'windows-desktop-evidence-fixture.ps1'
    $pwsh = (Get-Process -Id $PID).Path
    $scenarios = [ordered]@{
        'optional-unavailable' = ''
        'missing-editor-marker' = 'Missing qualified 100% frames: editor'
        'missing-window' = 'Missing qualified 100% frames: editor'
        'wrong-size' = 'Missing qualified 100% frames: editor'
        'wrong-dpi' = 'Missing qualified 100% frames: editor'
        'size-drift-after-copy' = 'Missing qualified 100% frames: editor'
        'multi-monitor' = 'requires exactly one active display'
        'cloned-monitor' = 'requires exactly one active display'
        'topology-before-write' = 'requires exactly one active display'
        'unknown-topology' = 'fixture topology query failed'
        'restore-api-error' = 'ChangeDisplaySettings returned -1'
        'restore-mode-mismatch' = 'Restore readback mismatch: widthPx'
        'restore-scale-mismatch' = 'Restore readback mismatch: scalePercent'
    }
    foreach ($scenario in $scenarios.Keys) {
        $directory = Join-Path $root $scenario
        $log = Join-Path $root "$scenario.log"
        & $pwsh -NoProfile -NonInteractive -File $windowsFixture -Scenario $scenario `
            -FixtureRoot $appRoot.FullName -EvidenceDir $directory *> $log
        $exit = $LASTEXITCODE
        $transcript = Get-Content -Raw -LiteralPath $log
        try {
            $expectedError = $scenarios[$scenario]
            Assert-Equals ([bool]$expectedError) ($exit -ne 0) 'Nonzero exit'
            $reportPath = Join-Path $directory 'environment.json'
            $report = Get-Content -Raw -LiteralPath $reportPath | ConvertFrom-Json
            $digest = (Get-FileHash -LiteralPath $reportPath -Algorithm SHA256).Hash.ToLowerInvariant()
            if ("$digest  environment.json" -cnotin (Get-Content -LiteralPath (Join-Path $directory 'SHA256SUMS'))) {
                throw 'The persisted report is not in the hash manifest'
            }
            $tracePath = "$directory.trace"
            if ($scenario -in @('multi-monitor', 'cloned-monitor', 'unknown-topology', 'topology-before-write')) {
                if (Test-Path -LiteralPath $tracePath) { throw 'Unsafe topology attempted a display change or app launch' }
                Assert-Equals 0 $report.captures.Count 'No captures attempted'
                if ($scenario -eq 'topology-before-write') {
                    Assert-Equals 'failed' $report.displayRestoration.status 'Restoration refused unsafe topology'
                    if (($report.displayRestoration.errors -join '; ') -notlike '*Restore topology:*') { throw 'Restore refusal not in report' }
                } else {
                    Assert-Equals 'not-attempted' $report.displayRestoration.status 'No restoration writes attempted'
                }
                Assert-Equals 'failed' $report.baseline.status 'Baseline refused'
                if ($report.error -notlike "*$expectedError*") { throw 'Unsafe topology reason missing from report' }
                if ($scenario -ne 'unknown-topology') {
                    Assert-Equals 2 $report.displayTopology.activePaths 'Active paths recorded'
                    Assert-Equals $(if ($scenario -eq 'cloned-monitor') { 1 } else { 2 }) $report.displayTopology.logicalMonitors 'Logical monitors recorded'
                }
                continue
            }
            $trace = Get-Content -LiteralPath $tracePath
            $baseline = @($report.captures | Where-Object expectedScalePercent -eq 100)
            $published = @($baseline | Where-Object status -eq 'captured' | ForEach-Object view | Sort-Object)
            $frames = @(Get-ChildItem -LiteralPath $directory -Filter '*-100pct.png')
            Assert-Equals 5 $baseline.Count 'Five baseline views attempted'
            Assert-Equals 1024 $report.initialDisplay.widthPx 'Initial display mode saved'
            Assert-Equals 1440 $report.finalDisplayBeforeRestore.widthPx 'Changed mode observed before restoration'
            Assert-Equals 'mode:1440' $trace[0] 'Display mode was changed'
            if ('mode:1024' -cnotin $trace) { throw 'No attempt to restore the original display mode' }
            Assert-Equals 'not-obtained' $report.optional150.status 'No optional evidence claimed'
            if ($scenario -in @('missing-editor-marker', 'missing-window', 'wrong-size', 'wrong-dpi', 'size-drift-after-copy')) {
                Assert-Equals 'editor' ($report.baseline.missing -join ',') 'Editor is required and cannot be credited'
                Assert-Equals 'failed' $report.baseline.status 'Baseline 4/5 is fatal'
                Assert-Equals 'board,calendar,schedule,table' ($published -join ',') 'Other views still qualified'
                Assert-Equals 4 $frames.Count 'Exactly four baseline files'
                $editor = $baseline | Where-Object view -eq editor
                $expectedFrameError = if ($scenario -in @('wrong-size', 'wrong-dpi', 'size-drift-after-copy')) { 'Expected 100%, 96 DPI and 1280x800 DIPs' } else { 'No visible client window' }
                if ($editor.error -notlike "*$expectedFrameError*") { throw "Unexpected editor error: $($editor.error)" }
                Assert-Equals ($scenario -eq 'size-drift-after-copy') ('frame:editor-100pct.partial' -cin $trace) 'Only post-copy geometry drift may start a copy'
                if (Test-Path -LiteralPath (Join-Path $directory 'editor-100pct.partial')) { throw 'Rejected partial editor image was not removed' }
                if ('scale:150' -cin $trace) { throw 'Optional capture attempted after a failed baseline' }
            } else {
                Assert-Equals 'captured' $report.baseline.status 'Baseline passed independently of restoration and optional capture'
                Assert-Equals 'board,calendar,editor,schedule,table' ($published -join ',') 'Exact five baseline views'
                Assert-Equals 5 $frames.Count 'Exactly five baseline files'
                if ('scale:150' -cnotin $trace) { throw 'Requested optional scale was never attempted' }
            }
            if ($scenario -like 'restore-*') {
                Assert-Equals 'failed' $report.displayRestoration.status 'Restoration is a hard gate'
                if (($report.displayRestoration.errors -join '; ') -notlike "*$expectedError*") { throw "Restore error missing: $expectedError" }
                if ($scenario -eq 'restore-scale-mismatch') {
                    if ('scale:100' -cnotin $trace) { throw 'No attempt to restore the initial scale' }
                    Assert-Equals 150 $report.restoredDisplay.scalePercent 'Mismatched scale readback persisted'
                } else {
                    Assert-Equals 1440 $report.restoredDisplay.widthPx 'Mismatched mode readback persisted'
                }
            } else {
                Assert-Equals 'verified' $report.displayRestoration.status 'Restoration verified by readback'
                Assert-Equals 1024 $report.restoredDisplay.widthPx 'Restored width'
            }
        } catch { throw "Desktop fixture '$scenario': $($_.Exception.Message)`n$transcript" }
        finally { Write-Host "Desktop evidence entry point: $scenario (exit $exit)" }
    }
    Write-Host 'Desktop evidence gate tests passed.'
} finally {
    Remove-Item -LiteralPath $root -Recurse -Force
}

# GitHub's pwsh wrapper propagates $LASTEXITCODE; it must not inherit the
# final child's deliberately nonzero exit code after all assertions pass.
exit 0
