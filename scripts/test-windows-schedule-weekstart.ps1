param(
    [Parameter(Mandatory = $true)] [string]$EvidenceDir
)

$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or $env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'This check changes the user regional preference; run it only on an isolated GitHub-hosted Windows runner.'
}

Add-Type @'
using System.Runtime.InteropServices;
using System.Text;

public static class ScheduleWeekStartNls {
    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern int GetLocaleInfoEx(string name, uint item, StringBuilder value, int count);

    public static int ReadUserFirstDay(StringBuilder value) {
        // The PowerShell binder converts $null to an empty managed string for
        // a string parameter. Empty selects the invariant locale, not the user.
        return GetLocaleInfoEx(null, 0x100c, value, value.Capacity);
    }

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SetLocaleInfoW(uint locale, uint item, string value);
}
'@

function Get-EffectiveFirstDay {
    $buffer = [System.Text.StringBuilder]::new(8)
    $count = [ScheduleWeekStartNls]::ReadUserFirstDay($buffer)
    $value = $buffer.ToString()
    if ($count -ne 2 -or $value -cnotmatch '^[0-6]$') {
        throw "Cannot read effective first weekday (NLS result: $count)."
    }
    return $value
}

function Set-EffectiveFirstDay([string]$Value) {
    if (-not [ScheduleWeekStartNls]::SetLocaleInfoW(0x0400, 0x100c, $Value)) {
        throw "Cannot set first weekday $Value (Win32 error: $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))."
    }
    $readback = Get-EffectiveFirstDay
    if ($readback -cne $Value) { throw "First weekday readback was $readback, expected $Value." }
}

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$app = Join-Path $root 'crates/kshift-windows-gpui/target/release/kshift-windows-gpui.exe'
$snapshot = Join-Path $root 'crates/kshift-windows/fixtures/snapshot.json'
New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$original = Get-EffectiveFirstDay
$originalTrace = $env:KSHIFT_SCHEDULE_TRACE
$originalSmoke = $env:KSHIFT_SMOKE_SECONDS

try {
    $env:KSHIFT_SCHEDULE_TRACE = '1'
    $env:KSHIFT_SMOKE_SECONDS = '4'
    foreach ($case in @(
        @{ Name = 'monday'; Value = '0'; Start = '2026-11-09'; End = '2026-11-15'; Day = 'Mon' },
        @{ Name = 'sunday'; Value = '6'; Start = '2026-11-15'; End = '2026-11-21'; Day = 'Sun' },
        @{ Name = 'monday-again'; Value = '0'; Start = '2026-11-09'; End = '2026-11-15'; Day = 'Mon' }
    )) {
        Set-EffectiveFirstDay $case.Value
        $stdout = Join-Path $EvidenceDir "$($case.Name).stdout.log"
        $stderr = Join-Path $EvidenceDir "$($case.Name).stderr.log"
        $proc = Start-Process -FilePath $app -ArgumentList @('--snapshot', "`"$snapshot`"", '--today', '2026-11-15', '--view', 'schedule') `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
        try {
            if (-not $proc.WaitForExit(20000)) { throw 'Planner smoke process did not quit.' }
            if ($proc.ExitCode -ne 0) { throw "Planner exited $($proc.ExitCode)." }
        } finally {
            if (-not $proc.HasExited) { $proc.Kill(); $proc.WaitForExit() }
            $proc.Dispose()
        }
        if ((Get-EffectiveFirstDay) -cne $case.Value) { throw 'Regional preference changed while the app ran.' }
        $trace = Get-Content -Raw $stderr
        $selection = "kshift-schedule render first=$($case.Day) selected=2026-11-15 start=$($case.Start) end=$($case.End) columns=7"
        if ($trace -cnotmatch "(?m)^kshift-schedule startup .* nls_result=2 nls_weekday=$($case.Value) effective=$($case.Day)\r?$") {
            throw "App did not read the expected user NLS weekday: $($case.Name). Trace: $trace"
        }
        if ($trace -cnotmatch "(?m)^$([regex]::Escape($selection))\r?$") {
            throw "Schedule did not render the expected range: $($case.Name). Trace: $trace"
        }
        Write-Output "$($case.Name): user NLS $($case.Value), $($case.Start)–$($case.End), fresh app process"
    }
} finally {
    $env:KSHIFT_SCHEDULE_TRACE = $originalTrace
    $env:KSHIFT_SMOKE_SECONDS = $originalSmoke
    Set-EffectiveFirstDay $original
    Write-Output "Restored user NLS first weekday $original."
}
