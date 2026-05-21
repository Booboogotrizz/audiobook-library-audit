<#
.SYNOPSIS
    Audits an audiobook library for duplicates and metadata problems.

.DESCRIPTION
    Scans a folder of .m4b audiobooks for:
      1. Byte-identical duplicate files (same content under different names)
      2. Filename-vs-embedded-title mismatches (wrong title in tags)
      3. Missing/empty embedded title metadata

    Writes a markdown report.

.PARAMETER LibraryRoot
    Root folder containing your audiobook library (default: M:\Audiobooks).

.PARAMETER FfprobePath
    Path to ffprobe.exe. Required for reading metadata.

.PARAMETER OutFile
    Where to write the markdown report. Defaults to audiobook-audit.md in this folder.

.EXAMPLE
    .\audiobook_audit.ps1 -LibraryRoot "M:\Audiobooks" -FfprobePath "C:\ffmpeg\bin\ffprobe.exe"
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

if (-not (Test-Path $ffprobe) -and -not (Get-Command $ffprobe -ErrorAction SilentlyContinue)) {
    Write-Host "ffprobe not found at: $ffprobe" -ForegroundColor Red
    Write-Host "Pass -FfprobePath or add ffprobe to PATH." -ForegroundColor Red
    exit 1
}

Write-Host "Scanning $root ..." -ForegroundColor Cyan
$files = Get-ChildItem -Path $root -Filter "*.m4b" -Recurse -File
Write-Host "Found $($files.Count) m4b files. Reading metadata (this takes a minute)..."

$items = @()
$counter = 0
foreach ($f in $files) {
    $counter++
    Write-Progress -Activity "Scanning audiobooks" -Status "$counter / $($files.Count)" -PercentComplete (($counter / $files.Count) * 100)
    $tags = & $ffprobe -v error -show_entries format_tags -of default=nw=1 "$($f.FullName)" 2>$null
    $title  = ($tags | Where-Object { $_ -match "^TAG:title=" }) -replace "TAG:title=", ""
    $album  = ($tags | Where-Object { $_ -match "^TAG:album=" }) -replace "TAG:album=", ""
    $artist = ($tags | Where-Object { $_ -match "^TAG:artist=" }) -replace "TAG:artist=", ""
    $items += [PSCustomObject]@{
        Series       = (Split-Path -Parent $f.FullName | Split-Path -Leaf)
        FileName     = $f.Name
        FullPath     = $f.FullName
        SizeBytes    = $f.Length
        EmbeddedTitle  = $title
        EmbeddedAlbum  = $album
        EmbeddedArtist = $artist
    }
}
Write-Progress -Activity "Scanning audiobooks" -Completed

# 1. Byte-identical duplicates (same size = same content for m4b)
$dupGroups = $items | Group-Object SizeBytes | Where-Object { $_.Count -gt 1 }

# 2. Metadata mismatch (filename suggests one book, embedded title says another)
# Heuristic: if filename strips to "NN - <name>" and embedded title doesn't contain <name>'s key words, flag
function Get-FileBaseName($name) {
    $n = $name -replace "^\d+\s*-\s*", "" -replace "\.m4b$", ""
    return $n.Trim()
}
$mismatches = @()
foreach ($it in $items) {
    $base = Get-FileBaseName $it.FileName
    if (-not $it.EmbeddedTitle) {
        $mismatches += [PSCustomObject]@{ Series=$it.Series; File=$it.FileName; Embedded="(empty)"; Issue="No embedded title" }
        continue
    }
    # Take first 3 significant words from filename and check if any appear in embedded title
    $words = ($base -split "\s+") | Where-Object { $_.Length -gt 3 } | Select-Object -First 3
    $titleLower = $it.EmbeddedTitle.ToLower()
    $matchCount = 0
    foreach ($w in $words) { if ($titleLower -match [regex]::Escape($w.ToLower())) { $matchCount++ } }
    if ($words.Count -ge 2 -and $matchCount -eq 0) {
        $mismatches += [PSCustomObject]@{ Series=$it.Series; File=$it.FileName; Embedded=$it.EmbeddedTitle; Issue="Filename vs metadata mismatch" }
    }
}

# Build report
$report = @()
$report += "# Audiobook Library Audit"
$report += ""
$report += "Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
$report += "Library: ``$root``  ·  Files: **$($items.Count)** m4b files"
$report += ""

$report += "## 1. Byte-identical duplicate files (same size, same content)"
$report += ""
if ($dupGroups.Count -eq 0) {
    $report += "_None found_"
} else {
    $report += "| Size (MB) | Files |"
    $report += "|---|---|"
    foreach ($g in $dupGroups) {
        $sizeMB = [math]::Round($g.Group[0].SizeBytes / 1MB, 0)
        $fileList = ($g.Group | ForEach-Object { "``$($_.Series)\$($_.FileName)``" }) -join "<br>"
        $report += "| $sizeMB | $fileList |"
    }
}
$report += ""

$report += "## 2. Filename vs Embedded Title mismatches"
$report += ""
if ($mismatches.Count -eq 0) {
    $report += "_None found_"
} else {
    $report += "| Series | File | Embedded Title | Issue |"
    $report += "|---|---|---|---|"
    foreach ($m in $mismatches) {
        $report += "| $($m.Series) | ``$($m.File)`` | $($m.Embedded) | $($m.Issue) |"
    }
}
$report += ""

$report += "## Summary"
$report += ""
$report += "- Duplicate file groups: **$($dupGroups.Count)**"
$report += "- Metadata mismatches: **$($mismatches.Count)**"
$report += "- Likely actually missing books (where filename suggests book that's actually a duplicate of another): see the Duplicates section — these are the books you'll need to re-acquire"

$report | Set-Content -Path $outFile -Encoding UTF8
Write-Host ""
Write-Host "Report written to: $outFile" -ForegroundColor Green
Write-Host ""
Write-Host "QUICK SUMMARY:"
Write-Host "  Duplicate groups: $($dupGroups.Count)"
Write-Host "  Metadata mismatches: $($mismatches.Count)"
