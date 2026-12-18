# dump-sheet-headers.ps1 - write a sheet's row-2 headers to a text file.
#
# WHY. "Is this DB column on the sheet at all?" is the question that decides
# which of three identical-looking defects you have (see diagnose-columns.ps1),
# and it is the one question none of the other scripts answer in bulk. Three
# columns were absent for seven months because nobody had ever diffed the two
# lists; the DB values looked like a vendor coverage gap.
#
# Read-only, and it writes to the Mac share so the diff happens in bash where
# the DB column list already is. ASCII ONLY.

param(
    [string]$Workbook  = 'C:\portfolio\Ycharts.xlsm',
    [string]$SheetName = 'Securities',
    [int]$HeaderRow    = 2,
    [string]$Out       = '\\Mac\Home\portfolio-refresh\inbox\sheet-headers.txt'
)

$ErrorActionPreference = 'Stop'
function Say($m) { Write-Host ("[hdr] " + $m) }

$excel = New-Object -ComObject Excel.Application
$excel.Visible = $false
$excel.DisplayAlerts = $false
$excel.EnableEvents = $false

$tmp = $null; $wb = $null
try {
    $tmp = $excel.Workbooks.Add()
    $excel.Calculation = -4135
    $excel.CalculateBeforeSave = $false
    $wb = $excel.Workbooks.Open($Workbook, $null, $true)

    $ws = $null
    foreach ($s in $wb.Worksheets) { if ($s.Name.Trim() -eq $SheetName) { $ws = $s; break } }
    if ($null -eq $ws) { throw "sheet '$SheetName' not found" }

    $lastCol = $ws.UsedRange.Column + $ws.UsedRange.Columns.Count - 1
    $lines = New-Object System.Collections.ArrayList
    for ($c = 1; $c -le $lastCol; $c++) {
        $h = [string]$ws.Cells.Item($HeaderRow, $c).Value2
        if (-not [string]::IsNullOrWhiteSpace($h)) { [void]$lines.Add($h.Trim()) }
    }
    Set-Content -Path $Out -Value $lines -Encoding ASCII
    Say ("wrote " + $lines.Count + " headers to " + $Out)
    $wb.Close($false); $wb = $null
}
finally {
    if ($null -ne $wb)  { try { $wb.Close($false)  } catch {} }
    if ($null -ne $tmp) { try { $tmp.Close($false) } catch {} }
    try { $excel.Quit() } catch {}
    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($excel)
}
