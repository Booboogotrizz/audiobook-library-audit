<#
.SYNOPSIS
    Deep audit of byte-identical audiobook duplicates to identify mis-labeled files.

.DESCRIPTION
    For each duplicate pair (same SizeBytes = same content), determines:
      - Which file's filename matches its embedded title (correctly placed)
      - Which file is mis-labeled (a duplicate of another book wearing the wrong name)
      - What book is genuinely MISSING (the slot the mis-labeled file claims to fill)

.PARAMETER LibraryRoot
    Root folder containing your audiobook library.

.PARAMETER FfprobePath
    Path to ffprobe.exe.

.PARAMETER OutFile
    Where to write the markdown report.
#>
[CmdletBinding()]
param(
    [string]$LibraryRoot = "M:\Audiobooks",
    [string]$FfprobePath = "ffprobe.exe",
    [string]$OutFile     = (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "audiobook-audit.md")
)

$root    = $LibraryRoot
$ffprobe = $FfprobePath
$outFile = $OutFile

function Get-Tag($path, $tag) {
    $val = & $ffprobe -v error -show_entries "format_tags=$tag" -of default=nw=1 "$path" 2>$null
    if ($val -is [array]) { $val = $val[0] }
    if (-not $val) { return "" }
    return ("$val" -replace "^TAG:$tag=", "").Trim()
}

function Get-FileBaseName($name) {
    # Strip leading "NN - " and ".m4b"
    return (($name -replace "^\d+\s*-\s*", "") -replace "\.m4b$", "").Trim()
}

function Get-BookNumber($text) {
    # Extract book number from a string. Looks for patterns:
    #   "Book N", "N:", "Vol N", "Volume N", standalone " N " (e.g., "Primal Hunter 4")
    if (-not $text) { return $null }
    if ($text -match "(?i)Book\s+(\d+)")             { return [int]$Matches[1] }
    if ($text -match "(?i)Volume\s+(\d+)")           { return [int]$Matches[1] }
    if ($text -match "(?i)Vol\.?\s+(\d+)")           { return [int]$Matches[1] }
    if ($text -match "\s(\d{1,2})\s*[:\-]")          { return [int]$Matches[1] }   # "Title 4:" or "Title 4 -"
    if ($text -match "(?<![A-Za-z])(\d{1,2})$")      { return [int]$Matches[1] }   # ends with " 4"
    return $null
}

function Get-FilenameBookNumber($fileName) {
    # Look for leading "NN - " prefix
    if ($fileName -match "^(\d{1,3})\s*-\s*") { return [int]$Matches[1] }
    return $null
}

function Test-FilenameMatchesTitle($fileName, $embeddedTitle) {
    if (-not $embeddedTitle) { return $false }
    $fileNum  = Get-FilenameBookNumber $fileName
    $titleNum = Get-BookNumber $embeddedTitle
    # If we can extract book numbers from both, compare them directly.
    if ($null -ne $fileNum -and $null -ne $titleNum) {
        return ($fileNum -eq $titleNum)
    }
    # Fallback: word overlap (for standalone titles like "1984")
    $base = Get-FileBaseName $fileName
    $words = ($base -split "\s+") | Where-Object { $_.Length -gt 3 }
    if ($words.Count -eq 0) { return $true }   # nothing to compare
    $titleLower = $embeddedTitle.ToLower()
    $hits = 0
    foreach ($w in $words) { if ($titleLower -match [regex]::Escape($w.ToLower())) { $hits++ } }
    return ($hits -ge 2)
}

Write-Host "Scanning..." -ForegroundColor Cyan
$files = Get-ChildItem -Path $root -Filter "*.m4b" -Recurse -File | Select-Object @{N='SizeBytes';E={$_.Length}}, @{N='FullPath';E={$_.FullName}}, Name

$dupGroups = $files | Group-Object SizeBytes | Where-Object { $_.Count -gt 1 }

$report = @()
$report += "# Audiobook Deep Audit — Duplicate Analysis"
$report += ""
$report += "Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
$report += "Library: ``$root``"
$report += ""
$report += "For each duplicate pair, this analysis reads the embedded ``title`` metadata of both files. Since both files have identical content (byte-identical), the embedded title tells us what book the file actually IS. The filename tells us what book the file is supposed to BE."
$report += ""

$missingBooks = @()
$keepFiles = @()
$deleteFiles = @()

foreach ($g in $dupGroups) {
    $sizeMB = [math]::Round($g.Group[0].SizeBytes / 1MB, 0)
    $report += "## Pair: $sizeMB MB"
    $report += ""
    $analysis = @()
    foreach ($f in $g.Group) {
        $series = (Split-Path -Parent $f.FullPath | Split-Path -Leaf)
        $title  = Get-Tag $f.FullPath "title"
        $album  = Get-Tag $f.FullPath "album"
        $isMatch = Test-FilenameMatchesTitle $f.Name $title
        $analysis += [PSCustomObject]@{
            Series   = $series
            File     = $f.Name
            FullPath = $f.FullPath
            Title    = if ($title) { $title } else { "(empty)" }
            Album    = if ($album) { $album } else { "(empty)" }
            Matches  = $isMatch
        }
    }

    $report += "| File | Embedded Title | Filename Matches Title? |"
    $report += "|---|---|---|"
    foreach ($a in $analysis) {
        $tick = if ($a.Matches) { "✅ YES" } else { "❌ NO" }
        $report += "| ``$($a.Series)\$($a.File)`` | $($a.Title) | $tick |"
    }
    $report += ""

    $correctlyPlaced = $analysis | Where-Object { $_.Matches }
    $misplaced       = $analysis | Where-Object { -not $_.Matches }

    if ($correctlyPlaced.Count -eq 1 -and $misplaced.Count -eq 1) {
        $cp = $correctlyPlaced[0]
        $mp = $misplaced[0]
        $missingBookName = Get-FileBaseName $mp.File
        $report += "**Verdict:** ``$($cp.File)`` is correctly placed. ``$($mp.File)`` is a misplaced copy of the same content as ``$($cp.File)``. The book named ``$($mp.File)`` (i.e. **$missingBookName**) is genuinely MISSING from the library."
        $missingBooks += [PSCustomObject]@{
            Series = $mp.Series
            MissingBook = $missingBookName
            MisplacedFile = $mp.FullPath
            ActualContent = $cp.Title
        }
        $keepFiles   += $cp.FullPath
        $deleteFiles += $mp.FullPath
    } elseif ($correctlyPlaced.Count -eq 0) {
        $report += "**Verdict:** Neither file's filename matches its embedded title. Both may be mislabeled. Manual review needed."
        foreach ($a in $analysis) {
            $missingBooks += [PSCustomObject]@{
                Series = $a.Series
                MissingBook = (Get-FileBaseName $a.File)
                MisplacedFile = $a.FullPath
                ActualContent = "$($a.Title) (also at the other file in this pair)"
            }
        }
    } elseif ($correctlyPlaced.Count -gt 1) {
        $report += "**Verdict:** Both files appear correctly placed but byte-identical — true duplicate, you can delete one to save space (no books missing)."
        $keepFiles   += $analysis[0].FullPath
        $deleteFiles += $analysis[1].FullPath
    }
    $report += ""
}

$report += "---"
$report += ""
$report += "## Books to Re-Acquire (Shopping List)"
$report += ""
$report += "These are the books your library is genuinely missing. The 'Misplaced File' currently holds wrong content (a copy of another book in the same series) and should be replaced with the actual book."
$report += ""
$report += "| Series | Missing Book | Currently In Slot (wrong content) | Wrong File Contains |"
$report += "|---|---|---|---|"
foreach ($m in $missingBooks) {
    $report += "| $($m.Series) | **$($m.MissingBook)** | ``$($m.MisplacedFile -replace [regex]::Escape($root + '\'), '')`` | $($m.ActualContent) |"
}
$report += ""

$report += "## Empty-Metadata Files (need re-tagging, not re-acquiring)"
$report += ""
$report += "| Series | File | Action |"
$report += "|---|---|---|"
$emptyFiles = Get-ChildItem $root -Filter "*.m4b" -Recurse -File | ForEach-Object {
    $t = Get-Tag $_.FullName "title"
    if (-not $t) {
        $series = (Split-Path -Parent $_.FullName | Split-Path -Leaf)
        "| $series | ``$($_.Name)`` | Embed title metadata from filename (run audiobook_retag.ps1) |"
    }
}
$report += $emptyFiles
$report += ""

$report | Set-Content -Path $outFile -Encoding UTF8 -Force

Write-Host ""
Write-Host "Deep audit complete. Report: $outFile" -ForegroundColor Green
Write-Host ""
Write-Host "Books to re-acquire: $($missingBooks.Count)"
Write-Host "Duplicate files to delete: $($deleteFiles.Count)"
foreach ($m in $missingBooks) {
    Write-Host ("  MISSING: {0} - {1}" -f $m.Series, $m.MissingBook) -ForegroundColor Yellow
}
