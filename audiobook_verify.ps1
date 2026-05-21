<#
.SYNOPSIS
    Re-runs the deep audit and prints a one-line clean/not-clean verdict.

.DESCRIPTION
    Call this after you've re-acquired missing or duplicate books to verify the
    library is now clean. Triggers an optional Jellyfin library rescan if a
    URL + API key are provided.

.PARAMETER AuditScript
    Path to audiobook_deep_audit.ps1. Defaults to the one next to this script.

.PARAMETER ReportPath
    Path to the markdown report written by the audit script.

.PARAMETER JellyfinUrl
    Optional Jellyfin base URL (e.g. http://192.168.1.10:8096). When set with
    -JellyfinApiKey, triggers a library rescan after the audit comes back clean.

.PARAMETER JellyfinApiKey
    Optional Jellyfin API key (Dashboard → API Keys).

.EXAMPLE
    .\audiobook_verify.ps1 -ReportPath .\audiobook-audit.md
#>
[CmdletBinding()]
param(
    [string]$AuditScript    = (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "audiobook_deep_audit.ps1"),
    [string]$ReportPath     = (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "audiobook-audit.md"),
    [string]$JellyfinUrl    = "",
    [string]$JellyfinApiKey = ""
)

Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Re-running audit on the audiobook library"
Write-Host "============================================" -ForegroundColor Cyan
& $AuditScript 2>&1 | Select-Object -Last 25
Write-Host ""

$content = Get-Content $ReportPath -Raw
$dupCount = ([regex]::Matches($content, "## Pair: ")).Count

Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  RESULT" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
if ($dupCount -eq 0) {
    Write-Host "  NO duplicate files found - library is clean!" -ForegroundColor Green
    Write-Host ""
    if ($JellyfinUrl -and $JellyfinApiKey) {
        Write-Host "  Triggering Jellyfin rescan: $JellyfinUrl" -ForegroundColor Cyan
        try {
            Invoke-RestMethod -Uri "$JellyfinUrl/Library/Refresh" -Method Post -Headers @{ 'X-Emby-Token' = $JellyfinApiKey } | Out-Null
            Write-Host "  Rescan triggered." -ForegroundColor Green
        } catch {
            Write-Host "  Rescan request failed: $_" -ForegroundColor Yellow
        }
    } else {
        Write-Host "  Trigger Jellyfin rescan manually: Dashboard -> Libraries -> Audiobooks -> Scan Library" -ForegroundColor Gray
        Write-Host "  Or pass -JellyfinUrl + -JellyfinApiKey to this script to auto-trigger." -ForegroundColor Gray
    }
} else {
    Write-Host "  $dupCount duplicate group(s) still detected." -ForegroundColor Yellow
    Write-Host "  Open report for details: $ReportPath" -ForegroundColor Yellow
}
