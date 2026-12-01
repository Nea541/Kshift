Add-Type -Path (Join-Path $PSScriptRoot "WindowsDesktopEvidence.cs")
Add-Type -AssemblyName System.Drawing.Common

# Use the same Display Settings control a user would use. If it is unavailable (e.g. Server
# images), report the failure. Never write DPI registry values or impersonate a monitor's DPI.
function Select-WindowsDesktopScale([int]$Percent, [scriptblock]$AssertSingleDisplay) {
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
    & $AssertSingleDisplay
    $expand.Expand()
    try {
        $itemName = [System.Windows.Automation.PropertyCondition]::new($ao::NameProperty, "${Percent}%")
        $itemType = [System.Windows.Automation.PropertyCondition]::new(
            $ao::ControlTypeProperty, [System.Windows.Automation.ControlType]::ListItem)
        $itemCondition = [System.Windows.Automation.AndCondition]::new($itemName, $itemType)
        $item = $combo.FindFirst($scope::Descendants, $itemCondition)
        if (-not $item) { $item = $window.FindFirst($scope::Descendants, $itemCondition) }
        if (-not $item) { throw "Display Settings did not expose the ${Percent}% scale option" }
        & $AssertSingleDisplay
        $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
    } finally {
        if ($expand.Current.ExpandCollapseState -eq "Expanded") { $expand.Collapse() }
    }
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
