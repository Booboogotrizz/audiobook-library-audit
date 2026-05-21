<#
.SYNOPSIS
    Fix m4b files that have empty/incorrect embedded title metadata by borrowing
    sibling metadata in the same series folder.

.DESCRIPTION
    Strategy:
      1. For each target file, find a sibling file in the same folder that HAS metadata.
      2. Borrow artist + album_artist + genre from sibling (same series = same author).
      3. Construct title from filename (the "NN - <Title>" portion).
      4. Build album in the same convention sibling uses (e.g., "Title: Series, Book N").
      5. Run ffmpeg -c copy (no re-encode, just rewrite container with new tags) to a temp file.
      6. Move temp file over the original.

.PARAMETER Targets
    Array of m4b file paths to retag. Typically these come from audiobook_audit.ps1
    output where Issue = "No embedded title".

.PARAMETER FfmpegPath
    Path to ffmpeg.exe.

.PARAMETER FfprobePath
    Path to ffprobe.exe.

.EXAMPLE
    $targets = Get-Content .\targets.txt
    .\audiobook_retag.ps1 -Targets $targets -FfmpegPath C:\ffmpeg\bin\ffmpeg.exe -FfprobePath C:\ffmpeg\bin\ffprobe.exe
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string[]]$Targets,
    [string]$FfmpegPath  = "ffmpeg.exe",
    [string]$FfprobePath = "ffprobe.exe"
)

$ffmpeg  = $FfmpegPath
$ffprobe = $FfprobePath
$targets = $Targets

function Get-Tag($path, $tag) {
    $val = & $ffprobe -v error -show_entries "format_tags=$tag" -of default=nw=1 "$path" 2>$null
    if ($val -is [array]) { $val = $val[0] }
    if (-not $val) { return "" }
    return ("$val" -replace "^TAG:$tag=", "").Trim()
}

function Get-FilenameBookNumber($fileName) {
    if ($fileName -match "^(\d{1,3})\s*-\s*") { return [int]$Matches[1] }
    return $null
}

function Get-FileBaseTitle($fileName) {
    # "07 - This Inevitable Ruin.m4b" -> "This Inevitable Ruin"
    return (($fileName -replace "^\d+\s*-\s*", "") -replace "\.m4b$", "").Trim()
}

foreach ($targetPath in $targets) {
    if (-not (Test-Path $targetPath)) {
        Write-Host "SKIP: not found: $targetPath" -ForegroundColor Yellow
        continue
    }

    $targetFile = Get-Item $targetPath
    $folder     = $targetFile.Directory.FullName
    $seriesName = $targetFile.Directory.Name
    $bookNum    = Get-FilenameBookNumber $targetFile.Name
    $bookTitle  = Get-FileBaseTitle $targetFile.Name

    Write-Host "============================================" -ForegroundColor Cyan
    Write-Host "Target: $($targetFile.Name)" -ForegroundColor Cyan
    Write-Host "  Series: $seriesName · Book #$bookNum · Title: $bookTitle"

    # Find a sibling file in the same folder WITH metadata to borrow author info
    $siblings = Get-ChildItem $folder -Filter "*.m4b" | Where-Object { $_.FullName -ne $targetFile.FullName }
    $artist = ""; $albumArtist = ""; $genre = "Audiobook"; $copyright = ""; $sampleAlbum = ""
    foreach ($sib in $siblings) {
        $a = Get-Tag $sib.FullName "artist"
        if ($a) {
            $artist      = $a
            $albumArtist = Get-Tag $sib.FullName "album_artist"
            $sampleAlbum = Get-Tag $sib.FullName "album"
            $genre       = Get-Tag $sib.FullName "genre"; if (-not $genre) { $genre = "Audiobook" }
            $copyright   = Get-Tag $sib.FullName "copyright"
            break
        }
    }
    if (-not $artist) {
        Write-Host "  WARN: no sibling with metadata found in $seriesName — using defaults" -ForegroundColor Yellow
        $artist = $seriesName
        $albumArtist = $seriesName
    }

    # Construct new title using same Audible convention as the sibling album shows
    # Sibling usually formatted: "<Book Title>: <Series>, Book <N>"
    # So we build: "<bookTitle>: <Series>, Book <bookNum>"
    if ($bookNum) {
        $newTitle = "{0}: {1}, Book {2}" -f $bookTitle, $seriesName, $bookNum
    } else {
        $newTitle = $bookTitle
    }
    $newAlbum = $newTitle

    Write-Host "  Artist:       $artist"
    Write-Host "  Album Artist: $albumArtist"
    Write-Host "  New Title:    $newTitle"
    Write-Host "  Genre:        $genre"

    # Build ffmpeg command
    $tempOut = "$($targetFile.FullName).tmp.m4b"
    $args = @(
        "-y",
        "-i", "$($targetFile.FullName)",
        "-map_metadata", "0",
        "-c", "copy",
        "-metadata", "title=$newTitle",
        "-metadata", "album=$newAlbum",
        "-metadata", "artist=$artist",
        "-metadata", "album_artist=$albumArtist",
        "-metadata", "genre=$genre",
        "-metadata", "track=$bookNum",
        "$tempOut"
    )
    if ($copyright) { $args += @("-metadata", "copyright=$copyright") }

    Write-Host "  Running ffmpeg..." -ForegroundColor Gray
    $result = & $ffmpeg @args 2>&1 | Select-String -Pattern "error|Error" -SimpleMatch
    if (Test-Path $tempOut) {
        $origSize = $targetFile.Length
        $newSize  = (Get-Item $tempOut).Length
        if ($newSize -gt ($origSize * 0.95)) {
            # File looks good (size within 5% of original). Replace.
            Remove-Item $targetFile.FullName -Force
            Move-Item $tempOut $targetFile.FullName -Force
            $newTitleCheck = Get-Tag $targetFile.FullName "title"
            Write-Host "  ✅ DONE — embedded title now: $newTitleCheck" -ForegroundColor Green
        } else {
            Remove-Item $tempOut -Force -ErrorAction SilentlyContinue
            Write-Host "  ❌ FAILED — temp file size too small ($newSize vs $origSize). Aborted." -ForegroundColor Red
        }
    } else {
        Write-Host "  ❌ FAILED — temp file not created. ffmpeg output:" -ForegroundColor Red
        Write-Host $result
    }
}

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "All files processed. Triggering Jellyfin to re-scan the affected files in its library would refresh metadata." -ForegroundColor Cyan
