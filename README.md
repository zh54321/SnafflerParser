# Snaffler Output File Parser
Especially in large environments, the Snaffler output gets very large and time-consuming to analyze.

This script parses the Snaffler output file (TSV format required) and:
- Beautifies results into readable tables and exports to TXT, CSV, HTML, JSON or PS Gridview.
- Generates an interactive HTML report with:
  - Filtering (severity, extension, modified year) and full-text search
  - Dynamic sorting
  - Keyword highlighting inside the preview text
  - Direct actions (open parent folder, download file, copy UNC, copy parent UNC)
  - Review workflow with persisted state:
    - ★ flagged (interesting)
    - ✓ done (reviewed)
  - Optional *unescape* mode for improved preview readability
  - Pagination for very large datasets
  - Column chooser (remembered for all reports)
  - Hosts overview (shares, findings per severity, review progress per host and share)
  - Export of the currently filtered view (visible columns, table order) as CSV, TSV or JSON, or its UNC paths as TXT; copy or download
  - Snaffler job metadata (start/end, host/user, timestamps, ...)
- Sorts output by *severity (Black/Red/Yellow/Green)* and then by modified date (default) or another field
- Exports all discovered *shares* to a text file
- Can export discovered shares as *Explorer++ bookmarks*

# Show Case
Parsing output file:

![Console Output](/images/parser_console.png "Console Output")

HTML output:
![HTML Output](/images/HTML_output.png "HTML Output")


Host view:  
![Host view](/images/host_view.png "Host view")


TXT output:
![TXT Output](/images/TXT_output.png "TXT Output")

# Preconditions and Usage
Snaffler must be executed with the `-y` switch in order to create an output file in the TSV format.

Example:
`.\Snaffler.exe -o snafflerout.txt -s -y`

## Simple Parse
Parse the file my_snaffler_output.txt and write output with default sorting (severity, date modified) and default output files (TXT, CSV, HTML).
```powershell
.\snafflerParser.ps1 -InputPath my_snaffler_output.txt
```

With no arguments, the parser reads `snafflerout.txt`. Reports are written to the current working directory using the input file's base name.

## Parameters and Compatibility

| Parameter | Legacy alias | Purpose / default |
| --- | --- | --- |
| `-InputPath` | `-in` | Snaffler TSV log; defaults to `snafflerout.txt` |
| `-SortBy` | `-sort` | Secondary sort field; defaults to `modified` |
| `-OutputFormat` | `-outformat` | `default`, `all`, `txt`, `csv`, `html`, or `json`; defaults to `default` |
| `-SplitBySeverity` | `-split` | Add a report per nonempty severity alongside the full reports |
| `-ShowGridView` | `-gridview` | Also save a GridView CSV and open the findings in Out-GridView |
| `-LoadGridView` | `-gridviewload` | Open a saved GridView CSV instead of parsing and exporting |
| `-GridViewPath` | `-gridin` | CSV for `-LoadGridView`; defaults to `<input base name>_loot_gridview.csv` in the current directory |
| `-ExplorerPath` | `-explorerpp` | Explorer++ executable; defaults to `.\Explorer++.exe` in the current directory |
| `-ExportBookmarks` | `-pte` | Replace Explorer++ Bookmarks Toolbar bookmarks with discovered shares |
| `-RunSnaffler` | `-snaffel` | Run `.\Snaffler.exe -s -y`, writing to `-InputPath`, then parse that log |
| `-Help` | — | Show full script help |

Use `.\snafflerParser.ps1 -Help` or `Get-Help .\snafflerParser.ps1 -Full` for parameter details and examples. `-Verbose` shows additional processing details.

## Output Options
The different file output options are:
- `-OutputFormat default` Write txt, csv and html (default)
- `-OutputFormat all` Write txt, csv, html and json
- `-OutputFormat txt` Write txt
- `-OutputFormat csv` Write csv
- `-OutputFormat html` Write html
- `-OutputFormat json` Write json

Use `-SplitBySeverity` to write additional reports for each nonempty finding severity (black, red, yellow, green). The full reports are still written.

## Run Snaffler and Parse

`-RunSnaffler` runs `.\Snaffler.exe -s -y`, using the resolved `-InputPath` as its `-o` output path, then parses that same log. The default is `snafflerout.txt` in the current working directory. Use `-InputPath` to choose a different filename or location.

```powershell
.\snafflerParser.ps1 -RunSnaffler
.\snafflerParser.ps1 -RunSnaffler -InputPath "logs\custom scan.tsv"
```

## HTML Report

### Features

- Pagination for large reports
- Full-text search (UNC / rule / keyword / content) with highlighting
- Filters:
  - Severity (Black / Red / Yellow / Green)
  - Status (★ flagged only / hide ✓ reviewed)
  - Modified year
  - File extension
  - Share
- Sorting by clicking table headers
- Keyword highlighting in preview content
- Actions per row:
  - Copy full UNC path
  - Copy parent UNC path
  - Open parent folder (`file://`)
  - Download file (`file://`)
- Column chooser
- *Hosts* overview: findings and review progress per host and share
  - Admin access (readable C$ / ADMIN$), domain controllers and server roles (SCCM, WSUS, CA, WDS, MDT, Abacus) marked
  - Export hosts, shares and counts (CSV, TSV, JSON, TXT)
- Report metadata header and **Job Info** window (input file, host/user, hash, timestamps, durations etc.)
- Dark / Light mode toggle


### Review workflow (★ / ✓)

Two checkboxes support a quick review process:

- ★ (flagged): mark interesting files to revisit
- ✓ (done): mark reviewed files

Keyboard navigation:
- Use *W/S* or *↑/↓* to move up/down within the checkbox column
- Use *A/D* or *←/→* to move between ★ and ✓
- Press *Space* to toggle the focused checkbox
- Shortcut keys:
  - `1` toggles ★
  - `2` toggles ✓
- Press `?` in the report to see all shortcuts

Filtering helpers:
- “★ Flagged only” to focus on flagged items
- “✓ Hide reviewed” to remove reviewed items from the view

Review marks are saved automatically in your browser's *localStorage*. Use **Progress** > **Export progress** / **Import progress** to back up or transfer all ★/✓ marks as JSON. Progress files work with reports generated from the same Snaffler input. Importing replaces marks for covered findings.

### Unescaping preview text

Snaffler escapes line breaks and other characters in preview content to display it in the terminal.  
The HTML report's toolbar has an **Unescape** toggle that converts common escaped sequences (like `\n`, `\r\n`, `\t`) into readable formatting.


Example:

![Unescape example](/images/unescape.png "Unescape example")

> Note: Unescaping may also change strings that were not originally escaped by Snaffler. Treat it as a readability aid.

## Sorting
Output is always grouped by severity (Black → Red → Yellow → Green).
Within each group you can sort by:
- `-SortBy modified` File modified date, newest first (default)
- `-SortBy keyword` Snaffler keyword, ascending
- `-SortBy unc` File UNC Path, ascending
- `-SortBy rule` Snaffler rule name, ascending

## Explorer++ Integration

Explorer++ is a lightweight alternative file explorer for Windows that supports running in a different user context, including the `/netonly` switch. This is especially useful during assessments where the workstation or VM is not domain-joined.

### What SnafflerParser does

When using the `-ExportBookmarks` switch, SnafflerParser integrates directly with Explorer++ by managing its `config.xml` file:

- Generates `config.xml` if it does not exist (portable mode)
- Ensures the *Bookmarks Toolbar* is enabled
- Removes existing bookmarks from the Explorer++ Bookmarks Toolbar before adding shares
- Creates a bookmark folder per host
- Adds all accessible shares as bookmarks under the corresponding host
- Allows quick navigation to shares without repeated authentication prompts

### Usage

1. Download Explorer++ from  
   https://github.com/derceg/explorerplusplus

2. Place `Explorer++.exe` in the current working directory, or specify its path with `-ExplorerPath`. Bookmark export manages `config.xml` beside that executable.

3. Parse the Snaffler output and export shares to Explorer++:
   ```powershell
   .\snafflerParser.ps1 -InputPath snafflerout.txt -ExportBookmarks
   ```
4. Launch Explorer++ under a different user context:
   ```powershell
   runas /user:DOMAIN\user /netonly Explorer++.exe
   ```
5. Use the Bookmarks Toolbar to browse discovered shares quickly.  
    ![Explorer++ Bookmarks](/images/explorerpp_bookmarks.png "Explorer++ Bookmarks")

Why this is useful:
- No need to authenticate separately for each share
- Works well from non-domain-joined systems

## Changelog

### 2026-12-06

#### New

- Hosts overview with discovered shares, finding counts, review progress and options to show only or hide individual hosts and shares. Hosts with admin access (readable C$ or ADMIN$), domain controllers and server roles (SCCM, WSUS, CA, WDS, MDT ...) are tagged in the Hosts overview and summarized in Job Info.
- Host filtering: search by detected role and show only hosts with readable admin shares. Host exports include Admin, DC and Roles fields.
- Reworked exports: copy or download filtered findings, hosts, shares and counts as CSV, TSV, JSON or TXT, depending on the selected content.
- Progress export/import as JSON to back up review marks or continue on another computer. Replaces **Save HTML**.
- Bulk review actions: flag, mark reviewed or clear marks for all findings matching the filters across all pages, with Undo.

#### Improved

- Faster parsing and more responsive HTML sorting, filtering and rendering for large datasets.
- Redesigned report controls with filter counts, active filter tags, visible sort indicators, review progress counters and pagination below the table.
- Review marks are shared across full, severity-split and re-sorted reports generated from the same Snaffler input. Column visibility preferences are remembered across reports.
- Clearer command-line parameters such as `-InputPath`, `-OutputFormat` and `-SplitBySeverity`, with previous names retained as aliases. Existing defaults, positional arguments and output filenames are preserved.
- Clearer console progress, findings summaries and saved-report locations, with additional details available through `-Verbose`.

#### Fixed

- `-RunSnaffler` now writes to the selected `-InputPath` and parses that same log, instead of always writing to `snafflerout.txt`.
- Incorrect severity counts when a severity has no findings, and restoration of cleared review marks. Reports now warn when browser storage is unavailable.
- Non-ASCII characters in exported files, and handling of special characters in HTML report data and UNC links.
- Loading saved GridView CSVs now uses the correct default filename and checks the selected CSV. Fixed custom Explorer++ executable paths.

### 2026-05-26

#### Fixed
- Content column no longer empty when parsing output from newer versions of Snaffler (>=1.0.244). Newer Snaffler adds an original-filename field before the content column (used for SCCM
  content-library files). The parser now handles both the old (13-column) and new (14-column) format transparently.
- No longer crashes when parsing output from an interrupted Snaffler job (missing end timestamp / duration).

### 2026-01-04

#### Improved
- Faster parsing, processing, and report generation (roughly 50% faster overall)
- Reduced HTML report size (roughly 60% smaller)
- Explorer++ integration: `Config.xml` will be generated if it does not exist. The bookmark bar will be enabled if disabled.
- HTML report overhaul
	- Pagination for large reports (major performance improvement for reports with >100k files)
	- Additional filters: Modified date (year-based filtering)
	- Improved file extension filtering
	- Dark/Light mode toggle directly in the report
	- Proper line wrapping for long UNC paths
	- Export filtered results to CSV
	- Persisted flagged (★) and reviewed (✓) states using local storage
	- Columns can be shown/hidden (settings stored per report)
	- Full-text search with keyword highlighting
	- Improved and more compact filter layout
	- Action bar with additional functions (copy full UNC path / copy parent folder path)
	- Header row with report metadata and an info modal
	- Button to unescape content


#### Fixed
- Added checks for illegal UNC paths (fixes issue #5)
- The pagination should fix issue #4

#### Removed
- Removed the `-lightmode` parameter.
- Removed the `-unescape` parameter.

### 2025-01-25

#### Improved
- Slightly improved performance
- Adjusted status messages

### 2025-01-21

#### New
- Custom checkboxes to support with the review process (feature request #3)
- Experimental unescape feature
- Dark mode

#### Improved
- General improvements HTML report


### 2025-01-17

#### Fixed
- Issue #2: Fixed: Spaces breaking in the open or download links
