Add-Type -Path (Join-Path $PSScriptRoot "WindowsDesktopEvidence.cs")
Add-Type -AssemblyName System.Drawing.Common

# The generic Settings Scale combo/option does not expose the selected monitor's
# CCD identity. Its window/selection can be stale after a single-screen swap.
# Until a monitor-bound control/API is available, never select through that UI.
function Select-WindowsDesktopScale([int]$Percent, $Display, [scriptblock]$AssertBoundDisplay) {
    & $AssertBoundDisplay
    throw [System.NotSupportedException]::new(
        "Refusing to set ${Percent}%: the Scale control cannot be bound to $($Display.DeviceName)'s active display path. Set the scale manually for separate evidence.")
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

Export-ModuleMember -Function Select-WindowsDesktopScale, Save-ClientFrame
