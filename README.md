# Audiobook Library Audit

PowerShell tools to find and fix problems in a local audiobook library (.m4b
files). Built for Jellyfin / Plex / Audiobookshelf users who've accumulated a
library across multiple acquisitions and conversions and want it tidy.

> 📚 This audits a library you already have on disk. It does NOT download
> audiobooks, monitor for new releases, or remove DRM. For release monitoring,
> see [audible-series-monitor](https://github.com/Booboogotrizz/audible-series-monitor).

## What it finds

| Problem | Why it matters |
|---|---|
| **Byte-identical duplicates** | Same file content under two different names — wastes space, confuses media servers |
| **Filename ↔ embedded title mismatches** | File named "Book 4" but metadata says "Book 7" — Jellyfin shows the wrong title |
| **Empty title metadata** | File has no embedded title at all — Jellyfin shows the filename, often badly |
| **Mis-labeled files in duplicate pairs** | When two files have the same content, one is correctly placed, one is in the wrong slot — identifies which is which |
| **Books "missing" because mis-labeled** | If a mis-labeled file is filling the slot of a different book, that other book is effectively missing |

## What it does

```
audiobook_audit.ps1          ──┐
                               │   Generates markdown report covering
                               ├─▶ duplicates, mismatches, empty tags.
                               │   Reads m4b metadata via ffprobe.
                               │
audiobook_deep_audit.ps1     ──┘
                                   For each duplicate pair, determines
                                   which file is mis-labeled and what
                                   book is genuinely missing.

audiobook_retag.ps1                Fixes empty metadata by borrowing
                                   tags from sibling files in the same
                                   series folder, rewriting via ffmpeg.

audiobook_verify.ps1               Re-runs the audit and prints clean/
                                   not-clean. Optionally triggers a
                                   Jellyfin library rescan.
```

## Requirements

- **PowerShell 5.1+** (Windows) or PowerShell 7+ (cross-platform)
- **ffprobe** and **ffmpeg** on PATH (or pass paths explicitly)
- An audiobook library organized as `<root>/<Series>/<NN - Title>.m4b` (the
  Audible folder convention)

Install ffmpeg on Windows: `winget install Gyan.FFmpeg`. On Linux/macOS: your
package manager.

## Usage

### 1. Initial audit

```powershell
.\audiobook_audit.ps1 -LibraryRoot "M:\Audiobooks" `
                     -FfprobePath "C:\ffmpeg\bin\ffprobe.exe" `
                     -OutFile audit-report.md
```

Open `audit-report.md` — three sections:
- **Duplicate file groups** — same size = same content
- **Filename ↔ metadata mismatches** — wrong title in tags
- **Empty embedded title** — no title at all

### 2. Deep audit (if duplicates were found)

```powershell
.\audiobook_deep_audit.ps1 -LibraryRoot "M:\Audiobooks" -FfprobePath "C:\ffmpeg\bin\ffprobe.exe"
```

For each duplicate pair, this determines:
- Which file is **correctly placed** (filename matches embedded title)
- Which file is the **mis-labeled copy** (filename and embedded title disagree)
- What **book is genuinely missing** (the slot the mis-labeled copy is occupying)

### 3. Retag files with empty metadata

```powershell
$targets = @(
    "M:\Audiobooks\Some Series\05 - Book Five.m4b",
    "M:\Audiobooks\Other Series\03 - Volume 3.m4b"
)
.\audiobook_retag.ps1 -Targets $targets `
                     -FfmpegPath "C:\ffmpeg\bin\ffmpeg.exe" `
                     -FfprobePath "C:\ffmpeg\bin\ffprobe.exe"
```

The retagger:
- Finds a sibling file in the same folder that HAS good metadata
- Borrows `artist`, `album_artist`, `genre` from the sibling (same series = same author)
- Constructs `title` from the filename (the `NN - <Title>` portion)
- Builds `album` in the convention the sibling uses
- Rewrites the m4b container with the new tags via `ffmpeg -c copy` (no re-encode)

Originals are replaced atomically — temp file written, then renamed over the original.

### 4. Verify clean

```powershell
.\audiobook_verify.ps1 -ReportPath audit-report.md
```

Re-runs the audit and prints a one-line verdict. Optionally pass
`-JellyfinUrl` and `-JellyfinApiKey` to auto-trigger a Jellyfin library rescan
when clean.

## Folder convention this expects

The audit relies on filenames following the Audible / FileBot convention:

```
<LibraryRoot>/
  <Series Name>/
    01 - Book Title.m4b
    02 - Book Title.m4b
    03 - Book Title.m4b
    ...
```

If your library uses a different layout (e.g., flat folder of individual books),
the duplicate detection still works but the mis-label / mismatch heuristics rely
on series-folder context and will produce less useful results.

## License

MIT
