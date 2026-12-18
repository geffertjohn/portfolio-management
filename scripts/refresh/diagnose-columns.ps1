# diagnose-columns.ps1 - report the formula state of named columns on a sheet.
#
# WHY THIS EXISTS. `fill-sheet-formulas.ps1` repairs a column whose fill-down
# STOPPED, and it is deliberately a no-op on a column that has no formula
# ANYWHERE: its `$src` is the last row with a formula, so `$src -eq 0` skips.
# That is the right behaviour - it never authors a `YCP()` string - but it
# means the two defects look identical from the outside, and both present as
# empty cells the importer reads as NULL.
#
# So before touching anything, answer the question the fill script cannot:
# does this column hold FORMULAS that stop, or VALUES that were pasted once?
# The answer decides the repair and whether the surviving figures are stale.
#
# Read-only. Opens the workbook, prints, closes WITHOUT saving. Even so it
# sets calculation to manual first, because this runs as SYSTEM with no
# YCharts add-in and a recalculation would turn every YCP() into #NAME?.
# ASCII ONLY.

param(
    [string]$Workbook  = 'C:\portfolio\Ycharts.xlsm',
    [string]$SheetName = 'Securities',
    [int]$HeaderRow    = 2,
    [int]$FirstDataRow = 3,
    [string[]]$Columns = @(
        'historical_sortino_1y',
        'historical_sortino_3y',
        'historical_sharpe_1y',
        'historical_sharpe_3y',      # control: this one works
        'max_drawdown_3y'            # control: this one works
    ),
    # Empty by default: the holdings probe costs a scan of ~2,800 rows per fund
    # and answers a different question. Pass tickers WITHOUT the vendor prefix.
    [string[]]$Holdings = @()
)

$ErrorActionPreference = 'Stop'
$NAME_ERR = -2146826259

function Say($m) { Write-Host ("[diag] " + $m) }

if (-not (Test-Path $Workbook)) { throw "workbook not found: $Workbook" }

$excel = New-Object -ComObject Excel.Application
$excel.Visible = $false
$excel.DisplayAlerts = $false
$excel.EnableEvents = $false      # do NOT let Workbook_Open fire the refresh

$tmp = $null; $wb = $null
try {
    $tmp = $excel.Workbooks.Add()
    $excel.Calculation = -4135    # xlCalculationManual
    $excel.CalculateBeforeSave = $false

    $wb = $excel.Workbooks.Open($Workbook, $null, $true)   # read-only
    Say ("opened read-only=" + $wb.ReadOnly + " calculation=" + $excel.Calculation)

    $ws = $null
    foreach ($s in $wb.Worksheets) { if ($s.Name.Trim() -eq $SheetName) { $ws = $s; break } }
    if ($null -eq $ws) { throw "sheet '$SheetName' not found" }

    $lastRow = $ws.UsedRange.Row + $ws.UsedRange.Rows.Count - 1
    $lastCol = $ws.UsedRange.Column + $ws.UsedRange.Columns.Count - 1
    Say ("sheet '" + $ws.Name + "' used range rows " + $ws.UsedRange.Row + "-" + $lastRow + ", cols 1-" + $lastCol)

    # Map header -> column index once.
    $byHeader = @{}
    for ($c = 1; $c -le $lastCol; $c++) {
        $h = [string]$ws.Cells.Item($HeaderRow, $c).Value2
        if (-not [string]::IsNullOrWhiteSpace($h)) { $byHeader[$h.Trim()] = $c }
    }
    Say ("headers found: " + $byHeader.Count)

    foreach ($name in $Columns) {
        if (-not $byHeader.ContainsKey($name)) {
            Say ("MISSING HEADER: " + $name)
            continue
        }
        $c = $byHeader[$name]
        $letter = ($ws.Cells.Item(1, $c).Address($false, $false) -replace '\d', '')

        $withFormula = New-Object System.Collections.ArrayList
        $withValue   = New-Object System.Collections.ArrayList
        $empty       = New-Object System.Collections.ArrayList
        $firstFormula = ''
        $lastFormulaRow = 0

        for ($r = $FirstDataRow; $r -le $lastRow; $r++) {
            $cell = $ws.Cells.Item($r, $c)
            $tick = [string]$ws.Cells.Item($r, 2).Value2     # col B holds the ticker
            if ([string]::IsNullOrWhiteSpace($tick)) { continue }   # unused spare row

            if ($cell.HasFormula) {
                [void]$withFormula.Add($r)
                $lastFormulaRow = $r
                if ($firstFormula -eq '') { $firstFormula = [string]$cell.Formula }
            } elseif ($null -ne $cell.Value2 -and -not [string]::IsNullOrWhiteSpace([string]$cell.Value2)) {
                [void]$withValue.Add($r)
            } else {
                [void]$empty.Add($r)
            }
        }

        Say ("--- " + $name + "  (col " + $letter + " / " + $c + ")")
        Say ("    formula : " + $withFormula.Count + " rows" + $(if ($lastFormulaRow) { " (last row " + $lastFormulaRow + ")" } else { "" }))
        Say ("    value   : " + $withValue.Count + " rows  <-- HARD VALUE, not a formula")
        Say ("    empty   : " + $empty.Count + " rows")
        if ($firstFormula -ne '') { Say ("    sample  : " + $firstFormula) }
        if ($withValue.Count -gt 0) {
            $show = $withValue | Select-Object -First 6
            Say ("    value rows: " + ($show -join ',') + $(if ($withValue.Count -gt 6) { ",..." } else { "" }))
            $r0 = $withValue[0]
            Say ("    e.g. row " + $r0 + " ticker=" + $ws.Cells.Item($r0, 2).Value2 + " value=" + $ws.Cells.Item($r0, $c).Value2)
        }
        if ($empty.Count -gt 0) {
            $show = $empty | Select-Object -First 6
            Say ("    empty rows: " + ($show -join ',') + $(if ($empty.Count -gt 6) { ",..." } else { "" }))
        }
    }

    # Holdings-sheet probe. Pass -Holdings to run it; it walks the 26-row blocks
    # and reports how many rows the vendor actually filled for a given fund.
    #
    # MATCH ON A SUFFIX, NOT EQUALITY. Column A is a live `='Securities '!B<row>`
    # reference and that column carries the vendor's PREFIXED symbol - `M:APDFX`
    # for a mutual fund, a bare ticker for an ETF. An equality test against
    # 'BIMIX' therefore finds nothing and reports "no block found", which reads
    # as a missing block when the block is fine. That is exactly how a first run
    # of this script mis-diagnosed seven funds.
    if ($Holdings.Count -gt 0) {
        $hs = $null
        foreach ($s in $wb.Worksheets) { if ($s.Name.Trim() -eq 'Holdings') { $hs = $s; break } }
        if ($null -eq $hs) {
            Say "--- Holdings sheet not found"
        } else {
            $hLast = $hs.UsedRange.Row + $hs.UsedRange.Rows.Count - 1
            Say ("--- Holdings sheet: used rows " + $hs.UsedRange.Row + "-" + $hLast)
            foreach ($t in $Holdings) {
                $blockRow = 0
                for ($r = 1; $r -le $hLast; $r++) {
                    $a = [string]$hs.Cells.Item($r, 1).Value2
                    if ($a -eq $t -or $a -like ("*:" + $t)) { $blockRow = $r; break }
                }
                if ($blockRow -eq 0) { Say ("    " + $t + ": no block found in col A"); continue }
                # Column C carries the holding identifier, D the weight.
                $rows = 0
                for ($r = $blockRow; $r -lt ($blockRow + 26); $r++) {
                    $v = $hs.Cells.Item($r, 3).Value2
                    if ($null -ne $v -and -not [string]::IsNullOrWhiteSpace([string]$v)) { $rows++ }
                }
                Say ("    " + $t + ": block row " + $blockRow +
                     ", colA=" + $hs.Cells.Item($blockRow, 1).Value2 +
                     ", marker=" + $hs.Cells.Item($blockRow, 2).Value2 +
                     ", " + $rows + " holding row(s) filled of 25")
            }
        }
    }

    $wb.Close($false); $wb = $null
}
finally {
    if ($null -ne $wb)  { try { $wb.Close($false)  } catch {} }
    if ($null -ne $tmp) { try { $tmp.Close($false) } catch {} }
    try { $excel.Quit() } catch {}
    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($excel)
}
Say "done (nothing saved)"
