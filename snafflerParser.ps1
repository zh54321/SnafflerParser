<#
	.Synopsis
	Snaffler output file parser
	.Description
	Split, sort and beautify the Snaffler output.
	Adds explorer++ integration for easy file and share browsing (runas /netonly support)
	.Parameter OutputFormat
	Output options: 
		- all : write txt, csv, html and json
		- txt : write txt
		- csv : write csv
		- json : write json
		- html : write html
		- default : write txt, csv, html
	Legacy alias: -outformat.
	.Parameter InputPath
	Input file (full path or file name)
	Defaults to snafflerout.txt
	Legacy alias: -in. Reports are written to the current working directory.
	.Parameter SortBy
	Field to sort output:
		- modified: File modified date (default)
		- keyword: Snaffler keyword
		- unc: File UNC Path
		- rule: Snaffler rule name
	Severity is always the primary sort. Modified dates sort newest first; other fields sort ascending.
	Legacy alias: -sort.
	.Parameter SplitBySeverity
	Write additional export files for each nonempty severity (black, red, yellow, green), keeping the full reports.
	Legacy alias: -split.
	.Parameter ShowGridView
	Parse and export the normal reports, save a GridView CSV, then open the findings in Out-GridView.
	Selected rows are opened in Explorer++.
	Legacy alias: -gridview.
	.Parameter LoadGridView
	Open a saved GridView CSV instead of parsing and exporting reports. Export options are ignored in this mode.
	Selected rows are opened in Explorer++.
	Legacy alias: -gridviewload.
	.Parameter GridViewPath
	GridView CSV to open with -LoadGridView (full path or filename).
	Defaults to <input name without extension>_loot_gridview.csv in the current working directory
	(snafflerout_loot_gridview.csv for the default InputPath).
	Legacy alias: -gridin.
	.Parameter ExplorerPath
	Explorer++ executable used for selected GridView rows and to locate config.xml for bookmark export.
	Defaults to .\Explorer++.exe relative to the current working directory.
	Legacy alias: -explorerpp.
	.Parameter ExportBookmarks
	Replace existing Explorer++ Bookmarks Toolbar bookmarks with discovered shares, grouped by host.
	Creates or updates config.xml beside ExplorerPath for portable mode.
	Legacy alias: -pte.
	.Parameter RunSnaffler
	Run .\Snaffler.exe -o <resolved InputPath> -s -y, then parse the generated log.
	Defaults to snafflerout.txt in the current working directory. Use InputPath to choose another log path.
	Legacy alias: -snaffel.
	.Parameter Help
	Show full script help without parsing or exporting.
	.Example
	.\snafflerparser.ps1 
	(will try to load snafflerout.txt and output in HTML, CSV and TXT format)
	.Example
	.\snafflerparser.ps1 -InputPath mysnaffleroutput.tsv
	(will try to load mysnaffleroutput.tsv in HTML, CSV and TXT format)
	.Example
	.\snafflerparser.ps1 -OutputFormat csv -SplitBySeverity
	(will store results as CSV and write additional files by severity)
	.Example
	.\snafflerparser.ps1 -SortBy unc
	(will sort by the column unc)
	.Example
	.\snafflerparser.ps1 -ShowGridView
	(Will  additionally show the output in PS Gridview and save the gridview for later use)
	.Example
	.\snafflerparser.ps1 -LoadGridView
	(Load an existing gridview (defaults to snafflerout_loot_gridview.csv))
	.Example
	.\snafflerparser.ps1 -LoadGridView -GridViewPath mygridviewfile.csv
	(Load specific gridview file)
	.Example
	.\snafflerparser.ps1 -ExportBookmarks
	(Add Shares as Bookmarks to explorer++)

	.LINK
	https://github.com/zh54321/snaffler_parser
#>
[CmdletBinding()]
Param (
	[Alias('in')]
	[Parameter(Position = 0)]
	[String]
	$InputPath = 'snafflerout.txt',
	[Alias('sort')]
	[Parameter(Position = 1)]
	[ValidateSet("modified", "keyword", "rule", "unc")]
	[String]
	$SortBy = "modified",
	[Alias('outformat')]
	[Parameter(Position = 2)]
	[ValidateSet("all", "csv", "txt", "json","html","default")]
	[String]
	$OutputFormat = "default",
	[Alias('gridview')]
	[switch]
	$ShowGridView,
	[Alias('gridviewload')]
	[switch]
	$LoadGridView,
	[Alias('split')]
	[switch]
	$SplitBySeverity,
	[Alias('gridin')]
	[Parameter(Position = 3)]
	[String]
	$GridViewPath = '',
	# Preserve the formerly unambiguous -ex and -exp abbreviations.
	[Alias('explorerpp', 'ex', 'exp')]
	[Parameter(Position = 4)]
	[String]
	$ExplorerPath = '.\Explorer++.exe',
	[Alias('pte')]
	[switch]
	$ExportBookmarks,
	[Alias('snaffel')]
	[switch]
	$RunSnaffler,
	[switch]
	$Help
)

# 5.1 writes a "#TYPE ..." header unless -NoTypeInformation is passed;
# PowerShell 7 omits it by default and 7.7+ warns that the switch is obsolete.
$csvTypeParam = @{}
if ($PSVersionTable.PSVersion.Major -le 5) { $csvTypeParam.NoTypeInformation = $true }


# Function section-----------------------------------------------------------------------------------

function Format-TimePrettyUtc {
    param([object]$value)

    if ($null -eq $value -or [string]::IsNullOrWhiteSpace([string]$value)) { return "" }

    try {
        switch ($value.GetType().FullName) {
            'System.DateTimeOffset' { return $value.ToUniversalTime().ToString("yyyy-MM-dd HH:mm:ss 'UTC'") }
            'System.DateTime'       { return ([DateTime]$value).ToUniversalTime().ToString("yyyy-MM-dd HH:mm:ss 'UTC'") }
            default {
                # Try to parse string as DateTimeOffset first (handles Z nicely)
                $dto = [DateTimeOffset]::Parse(
                    [string]$value,
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [System.Globalization.DateTimeStyles]::AssumeUniversal
                )
                return $dto.ToUniversalTime().ToString("yyyy-MM-dd HH:mm:ss 'UTC'")
            }
        }
    } catch {
        # If parsing fails, just return original string
        return [string]$value
    }
}

function Format-DurationPretty {
    param([Nullable[TimeSpan]]$ts)

    if ($null -eq $ts) { return "" }

    $parts = @()

    if ($ts.Days    -gt 0) { $parts += "$($ts.Days)d" }
    if ($ts.Hours   -gt 0) { $parts += "$($ts.Hours)h" }
    if ($ts.Minutes -gt 0) { $parts += "$($ts.Minutes)m" }

    # Round to whole seconds (0.5s rounds up)
    $totalSecondsRounded = [int][math]::Round($ts.TotalSeconds, 0, [MidpointRounding]::AwayFromZero)

    if ($parts.Count -gt 0) {
        # show remaining seconds within the minute (also whole)
        $secWithinMinute = $totalSecondsRounded % 60
        $parts += ("{0}s" -f $secWithinMinute)
    } else {
        # only seconds (whole)
        $parts += ("{0}s" -f $totalSecondsRounded)
    }

    return ($parts -join " ")
}

function Start-CliStage([string]$Label, [string]$Text) {
    $script:activeCliStage = $Label
    if ($VerbosePreference -eq 'Continue') {
        Write-Host "[$Label] $Text ..."
    } else {
        Write-Host "[$Label] $Text ... " -NoNewline
    }
}

function Complete-CliStage {
    if ($VerbosePreference -eq 'Continue') {
        Write-Host "[$script:activeCliStage] done" -ForegroundColor Green
    } else {
        Write-Host 'done' -ForegroundColor Green
    }
    $script:activeCliStage = $null
}

function Format-FileSize([long]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:0.##} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:0.##} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:0.##} KB' -f ($Bytes / 1KB)) }
    return "$Bytes bytes"
}

function Add-ReportFile([string]$Path, [string]$Format) {
    $script:reportFiles.Add([pscustomobject]@{ Format = $Format; Path = $Path })
    Write-Verbose "Saved: $Path"
}

function Write-ReportFiles {
    if ($script:reportsListed -or $script:reportFiles.Count -eq 0) { return }
    Write-Host ''
    Write-Host "Reports saved in $($PWD.Path):"
    $formatOrder = @{ HTML = 0; CSV = 1; TXT = 2; JSON = 3; Shares = 4; GridView = 5 }
    foreach ($report in ($script:reportFiles | Sort-Object { $formatOrder[$_.Format] }, Path)) {
        Write-Host ('  {0,-8} {1}' -f $report.Format, $report.Path)
    }
    $script:reportsListed = $true
}

function Write-FindingsSummary {
    Write-Host ''
    Write-Host ("[+] Findings: {0:N0} | " -f $filesum) -NoNewline
    Write-Host ("Black: {0:N0}" -f $blackscount) -ForegroundColor DarkGray -NoNewline
    Write-Host ' | ' -NoNewline
    Write-Host ("Red: {0:N0}" -f $redscount) -ForegroundColor Red -NoNewline
    Write-Host ' | ' -NoNewline
    Write-Host ("Yellow: {0:N0}" -f $yellowscount) -ForegroundColor Yellow -NoNewline
    Write-Host ' | ' -NoNewline
    Write-Host ("Green: {0:N0}" -f $greenscount) -ForegroundColor Green
    Write-Host ("[+] Shares: {0:N0}" -f $shareCount)
}



function gridview($action){
	if ($action -eq "load") {
		# Default: the file -ShowGridView writes for this input (<input name without extension>_loot_gridview.csv)
		$gridPath = if ($GridViewPath) { $GridViewPath } else { "$([System.IO.Path]::GetFileNameWithoutExtension($inPath))_loot_gridview.csv" }
		Write-Host "  CSV     $gridPath"
		if (!(Test-Path -LiteralPath $gridPath -PathType Leaf)) {
			throw "GridView CSV not found: $gridPath. Use -GridViewPath to specify the CSV file."
		}
		Write-Host ''
		Write-Host '[GridView] Opening saved findings. Select rows to browse in Explorer++.'
		$passthruobjec = Import-Csv -LiteralPath $gridPath -Encoding UTF8 |  Out-GridView -Title "FullView" -PassThru

	} elseif ($action -eq "start") {
		Write-Host ''
		Write-Host '[GridView] Opening findings. Select rows to browse in Explorer++.'
		$passthruobjec = $fulloutput | Out-GridView -Title "FullView" -PassThru
	}
	$countpassthruobjec = $passthruobjec | Measure-Object -Line -Property unc
	if ($countpassthruobjec.lines -ge 1) {
		if (!(Test-Path -LiteralPath $ExplorerPath -PathType Leaf)) {
			throw "Explorer++ not found: $ExplorerPath. Use -ExplorerPath to specify the executable."
		} else {
			Write-Host ("[Explorer++] Opening {0:N0} selected locations." -f $countpassthruobjec.lines)
			Write-Host '[i] Use runas /netonly for a different user; disable multiple instances for tabs.'
			foreach ($path in $passthruobjec.unc) {
				$pathtoopen = (Split-Path -Path $path -Parent)
				# Danger danger Invoke-Expression
				& $ExplorerPath $pathtoopen
				Start-Sleep -Milliseconds 500
			}
		}
	} else {
		Write-Host '[GridView] Closed without selecting any findings.'
	}
}


function explorerpp($objects) {

    $explorerppfolder = Split-Path $ExplorerPath
    $configPath = Join-Path $explorerppfolder "config.xml"

    # If ExplorerPath is ".\Explorer++.exe", Split-Path returns "."
    if ($explorerppfolder -eq ".") {
        $configPath = Join-Path $pwd "config.xml"
    }

    # -----------------------------
    # Default config.xml template
    # -----------------------------
    $defaultConfig = @'
<?xml version="1.0"?>
<!-- Preference file for Explorer++ generated by Snafflerparser-->
<ExplorerPlusPlus>
	<Settings>
		<Setting name="AllowMultipleInstances">yes</Setting>
		<Setting name="AlwaysOpenInNewTab">no</Setting>
		<Setting name="AlwaysShowTabBar">yes</Setting>
		<Setting name="AutoArrangeGlobal">yes</Setting>
		<Setting name="CheckBoxSelection">no</Setting>
		<Setting name="CloseMainWindowOnTabClose">yes</Setting>
		<Setting name="ConfirmCloseTabs">no</Setting>
		<Setting name="DisableFolderSizesNetworkRemovable">no</Setting>
		<Setting name="DisplayCentreColor" r="255" g="255" b="255"/>
		<Setting name="DisplayFont" Height="-13" Width="0" Weight="500" Italic="no" Underline="no" Strikeout="no" Font="Segoe UI"/>
		<Setting name="DisplaySurroundColor" r="0" g="94" b="138"/>
		<Setting name="DisplayTextColor" r="0" g="0" b="0"/>
		<Setting name="DisplayWindowWidth">300</Setting><Setting name="DisplayWindowHeight">90</Setting>
		<Setting name="DisplayWindowVertical">no</Setting>
		<Setting name="DoubleClickTabClose">yes</Setting>
		<Setting name="ExtendTabControl">no</Setting>
		<Setting name="ForceSameTabWidth">no</Setting>
		<Setting name="ForceSize">no</Setting>
		<Setting name="HandleZipFiles">no</Setting>
		<Setting name="HideLinkExtensionGlobal">no</Setting>
		<Setting name="HideSystemFilesGlobal">no</Setting>
		<Setting name="InfoTipType">0</Setting>
		<Setting name="InsertSorted">yes</Setting>
		<Setting name="Language">9</Setting>
		<Setting name="LargeToolbarIcons">no</Setting>
		<Setting name="LastSelectedTab">0</Setting>
		<Setting name="LockToolbars">yes</Setting>
		<Setting name="NextToCurrent">no</Setting>
		<Setting name="NewTabDirectory">::{20D04FE0-3AEA-1069-A2D8-08002B30309D}</Setting>
		<Setting name="OneClickActivate">no</Setting>
		<Setting name="OneClickActivateHoverTime">500</Setting>
		<Setting name="OverwriteExistingFilesConfirmation">yes</Setting>
		<Setting name="PlayNavigationSound">yes</Setting>
		<Setting name="ReplaceExplorerMode">1</Setting>
		<Setting name="ShowAddressBar">yes</Setting>
		<Setting name="ShowApplicationToolbar">yes</Setting>
		<Setting name="ShowBookmarksToolbar">yes</Setting>
		<Setting name="ShowDrivesToolbar">yes</Setting>
		<Setting name="ShowDisplayWindow">yes</Setting>
		<Setting name="ShowExtensions">yes</Setting>
		<Setting name="ShowFilePreviews">yes</Setting>
		<Setting name="ShowFolders">yes</Setting>
		<Setting name="ShowFolderSizes">no</Setting>
		<Setting name="ShowFriendlyDates">yes</Setting>
		<Setting name="ShowFullTitlePath">no</Setting>
		<Setting name="ShowGridlinesGlobal">yes</Setting>
		<Setting name="ShowHiddenGlobal">yes</Setting>
		<Setting name="ShowInfoTips">yes</Setting>
		<Setting name="ShowInGroupsGlobal">no</Setting>
		<Setting name="ShowPrivilegeLevelInTitleBar">no</Setting>
		<Setting name="ShowStatusBar">yes</Setting>
		<Setting name="ShowTabBarAtBottom">no</Setting>
		<Setting name="ShowTaskbarThumbnails">yes</Setting>
		<Setting name="ShowToolbar">yes</Setting>
		<Setting name="ShowUserNameTitleBar">no</Setting>
		<Setting name="SizeDisplayFormat">1</Setting>
		<Setting name="SortAscendingGlobal">yes</Setting>
		<Setting name="StartupMode">1</Setting>
		<Setting name="SynchronizeTreeview">yes</Setting>
		<Setting name="TVAutoExpandSelected">no</Setting>
		<Setting name="UseFullRowSelect">no</Setting>
		<Setting name="IconTheme">0</Setting>
		<Setting name="ToolbarState" Button0="Back" Button1="Forward" Button2="Up" Button3="Separator" Button4="Folders" Button5="Separator" Button6="Cut" Button7="Copy" Button8="Paste" Button9="Delete" Button10="Delete Permanently" Button11="Properties" Button12="Search" Button13="Separator" Button14="New Folder" Button15="Copy To" Button16="Move To" Button17="Separator" Button18="Views" Button19="Open Command Prompt" Button20="Refresh" Button21="Separator" Button22="Bookmark the current tab" Button23="Organize Bookmarks"/>
		<Setting name="TreeViewDelayEnabled">no</Setting>
		<Setting name="TreeViewWidth">208</Setting>
		<Setting name="ViewModeGlobal">1</Setting>
	</Settings>
	<WindowPosition>
		<Setting name="Position" Flags="0" ShowCmd="1" MinPositionX="0" MinPositionY="0" MaxPositionX="-1" MaxPositionY="-1" NormalPositionLeft="68" NormalPositionTop="64" NormalPositionRight="3368" NormalPositionBottom="1113"/>
	</WindowPosition>
	<Tabs>
		<Tab name="0" Directory="::{20D04FE0-3AEA-1069-A2D8-08002B30309D}" ApplyFilter="no" AutoArrange="yes" Filter="" FilterCaseSensitive="no" ShowHidden="yes" ShowInGroups="no" SortAscending="yes" SortMode="1" ViewMode="1" Locked="no" AddressLocked="no" UseCustomName="no" CustomName="">
			<Columns>
				<Column name="Generic" Name="yes" Name_Width="150" Type="yes" Type_Width="150" Size="yes" Size_Width="150" DateModified="yes" DateModified_Width="150" Attributes="no" Attributes_Width="150" SizeOnDisk="no" SizeOnDisk_Width="150" ShortName="no" ShortName_Width="150" Owner="no" Owner_Width="150" ProductName="no" ProductName_Width="150" Company="no" Company_Width="150" Description="no" Description_Width="150" FileVersion="no" FileVersion_Width="150" ProductVersion="no" ProductVersion_Width="150" ShortcutTo="no" ShortcutTo_Width="150" HardLinks="no" HardLinks_Width="150" Extension="no" Extension_Width="150" Created="no" Created_Width="150" Accessed="no" Accessed_Width="150" Title="no" Title_Width="150" Subject="no" Subject_Width="150" Author="no" Author_Width="150" Keywords="no" Keywords_Width="150" Comment="no" Comment_Width="150" CameraModel="no" CameraModel_Width="150" DateTaken="no" DateTaken_Width="150" Width="no" Width_Width="150" Height="no" Height_Width="150" MediaBitrate="no" MediaBitrate_Width="150" MediaCopyright="no" MediaCopyright_Width="150" MediaDuration="no" MediaDuration_Width="150" MediaProtected="no" MediaProtected_Width="150" MediaRating="no" MediaRating_Width="150" MediaAlbumArtist="no" MediaAlbumArtist_Width="150" MediaAlbum="no" MediaAlbum_Width="150" MediaBeatsPerMinute="no" MediaBeatsPerMinute_Width="150" MediaComposer="no" MediaComposer_Width="150" MediaConductor="no" MediaConductor_Width="150" MediaDirector="no" MediaDirector_Width="150" MediaGenre="no" MediaGenre_Width="150" MediaLanguage="no" MediaLanguage_Width="150" MediaBroadcastDate="no" MediaBroadcastDate_Width="150" MediaChannel="no" MediaChannel_Width="150" MediaStationName="no" MediaStationName_Width="150" MediaMood="no" MediaMood_Width="150" MediaParentalRating="no" MediaParentalRating_Width="150" MediaParentalRatingReason="no" MediaParentalRatingReason_Width="150" MediaPeriod="no" MediaPeriod_Width="150" MediaProducer="no" MediaProducer_Width="150" MediaPublisher="no" MediaPublisher_Width="150" MediaWriter="no" MediaWriter_Width="150" MediaYear="no" MediaYear_Width="150"/>
				<Column name="MyComputer" Name="yes" Name_Width="150" Type="yes" Type_Width="150" TotalSize="yes" TotalSize_Width="150" FreeSpace="yes" FreeSpace_Width="150" VirtualComments="no" VirtualComments_Width="150" FileSystem="no" FileSystem_Width="150"/>
				<Column name="ControlPanel" Name="yes" Name_Width="150" VirtualComments="yes" VirtualComments_Width="150"/>
				<Column name="RecycleBin" Name="yes" Name_Width="150" OriginalLocation="yes" OriginalLocation_Width="150" DateDeleted="yes" DateDeleted_Width="150" Size="yes" Size_Width="150" Type="yes" Type_Width="150" DateModified="yes" DateModified_Width="150"/>
				<Column name="Printers" Name="yes" Name_Width="150" Documents="yes" Documents_Width="150" Status="yes" Status_Width="150" PrinterComments="yes" PrinterComments_Width="150" PrinterLocation="yes" PrinterLocation_Width="150" PrinterModel="yes" PrinterModel_Width="150"/>
				<Column name="Network" Name="yes" Name_Width="150" Type="yes" Type_Width="150" NetworkAdaptorStatus="yes" NetworkAdaptorStatus_Width="150" Owner="yes" Owner_Width="150"/>
				<Column name="NetworkPlaces" Name="yes" Name_Width="150" VirtualComments="yes" VirtualComments_Width="150"/>
			</Columns>
		</Tab>
	</Tabs>
	<DefaultColumns>
		<Column name="Generic" Name="yes" Name_Width="150" Type="yes" Type_Width="150" Size="yes" Size_Width="150" DateModified="yes" DateModified_Width="150" Attributes="no" Attributes_Width="150" SizeOnDisk="no" SizeOnDisk_Width="150" ShortName="no" ShortName_Width="150" Owner="no" Owner_Width="150" ProductName="no" ProductName_Width="150" Company="no" Company_Width="150" Description="no" Description_Width="150" FileVersion="no" FileVersion_Width="150" ProductVersion="no" ProductVersion_Width="150" ShortcutTo="no" ShortcutTo_Width="150" HardLinks="no" HardLinks_Width="150" Extension="no" Extension_Width="150" Created="no" Created_Width="150" Accessed="no" Accessed_Width="150" Title="no" Title_Width="150" Subject="no" Subject_Width="150" Author="no" Author_Width="150" Keywords="no" Keywords_Width="150" Comment="no" Comment_Width="150" CameraModel="no" CameraModel_Width="150" DateTaken="no" DateTaken_Width="150" Width="no" Width_Width="150" Height="no" Height_Width="150" MediaBitrate="no" MediaBitrate_Width="150" MediaCopyright="no" MediaCopyright_Width="150" MediaDuration="no" MediaDuration_Width="150" MediaProtected="no" MediaProtected_Width="150" MediaRating="no" MediaRating_Width="150" MediaAlbumArtist="no" MediaAlbumArtist_Width="150" MediaAlbum="no" MediaAlbum_Width="150" MediaBeatsPerMinute="no" MediaBeatsPerMinute_Width="150" MediaComposer="no" MediaComposer_Width="150" MediaConductor="no" MediaConductor_Width="150" MediaDirector="no" MediaDirector_Width="150" MediaGenre="no" MediaGenre_Width="150" MediaLanguage="no" MediaLanguage_Width="150" MediaBroadcastDate="no" MediaBroadcastDate_Width="150" MediaChannel="no" MediaChannel_Width="150" MediaStationName="no" MediaStationName_Width="150" MediaMood="no" MediaMood_Width="150" MediaParentalRating="no" MediaParentalRating_Width="150" MediaParentalRatingReason="no" MediaParentalRatingReason_Width="150" MediaPeriod="no" MediaPeriod_Width="150" MediaProducer="no" MediaProducer_Width="150" MediaPublisher="no" MediaPublisher_Width="150" MediaWriter="no" MediaWriter_Width="150" MediaYear="no" MediaYear_Width="150"/>
		<Column name="MyComputer" Name="yes" Name_Width="150" Type="yes" Type_Width="150" TotalSize="yes" TotalSize_Width="150" FreeSpace="yes" FreeSpace_Width="150" VirtualComments="no" VirtualComments_Width="150" FileSystem="no" FileSystem_Width="150"/>
		<Column name="ControlPanel" Name="yes" Name_Width="150" VirtualComments="yes" VirtualComments_Width="150"/>
		<Column name="RecycleBin" Name="yes" Name_Width="150" OriginalLocation="yes" OriginalLocation_Width="150" DateDeleted="yes" DateDeleted_Width="150" Size="yes" Size_Width="150" Type="yes" Type_Width="150" DateModified="yes" DateModified_Width="150"/>
		<Column name="Printers" Name="yes" Name_Width="150" Documents="yes" Documents_Width="150" Status="yes" Status_Width="150" PrinterComments="yes" PrinterComments_Width="150" PrinterLocation="yes" PrinterLocation_Width="150" PrinterModel="yes" PrinterModel_Width="150"/>
		<Column name="Network" Name="yes" Name_Width="150" Type="yes" Type_Width="150" NetworkAdaptorStatus="yes" NetworkAdaptorStatus_Width="150" Owner="yes" Owner_Width="150"/>
		<Column name="NetworkPlaces" Name="yes" Name_Width="150" VirtualComments="yes" VirtualComments_Width="150"/>
	</DefaultColumns>
	<Bookmarksv2>
		<PermanentItem name="BookmarksToolbar" DateCreatedLow="1671045276" DateCreatedHigh="31227119" DateModifiedLow="1671045276" DateModifiedHigh="31227119">
		</PermanentItem>
		<PermanentItem name="BookmarksMenu" DateCreatedLow="1671045276" DateCreatedHigh="31227119" DateModifiedLow="1671045276" DateModifiedHigh="31227119">
		</PermanentItem>
		<PermanentItem name="OtherBookmarks" DateCreatedLow="1671045276" DateCreatedHigh="31227119" DateModifiedLow="1671045276" DateModifiedHigh="31227119">
		</PermanentItem>
	</Bookmarksv2>
	<ApplicationToolbar>
		<ApplicationButton name="Notepad" Command="C:\Windows\System32\notepad.exe" ShowNameOnToolbar="yes"/>
		<ApplicationButton name="Notepad++" Command="&quot;C:\Program Files\Notepad++\notepad++.exe&quot;" ShowNameOnToolbar="yes"/>
	</ApplicationToolbar>
	<Toolbars>
		<Toolbar name="0" id="0" Style="769" Length="604"/>
		<Toolbar name="1" id="1" Style="257" Length="0"/>
		<Toolbar name="2" id="2" Style="769" Length="0"/>
		<Toolbar name="3" id="3" Style="769" Length="84"/>
		<Toolbar name="4" id="4" Style="777" Length="0"/>
	</Toolbars>
	<ColorRules>
		<ColorRule name="Compressed files" FilenamePattern="" CaseInsensitive="no" Attributes="2048" r="0" g="0" b="255"/>
		<ColorRule name="Encrypted files" FilenamePattern="" CaseInsensitive="no" Attributes="16384" r="0" g="128" b="0"/>
	</ColorRules>
	<State>
	</State>
</ExplorerPlusPlus>
'@

    # -----------------------------
    # Load or create config.xml
    # -----------------------------
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        Write-Verbose "Creating Explorer++ config: $configPath"
        $defaultConfig | Out-File -LiteralPath $configPath -Encoding UTF8
    } else {
        Write-Verbose "Using Explorer++ config: $configPath"
    }

    # Load XML
    try {
        $xmlfile = [xml](Get-Content -LiteralPath $configPath)
    } catch {
        throw "Failed to read Explorer++ config at ${configPath}: $($_.Exception.Message)"
    }

    # -----------------------------
    # Ensure Settings/ShowBookmarksToolbar=yes
    # -----------------------------
    $settingsNode = $xmlfile.SelectSingleNode("/ExplorerPlusPlus/Settings")
    if (-not $settingsNode) {
        $settingsNode = $xmlfile.CreateElement("Settings")
        [void]$xmlfile.ExplorerPlusPlus.AppendChild($settingsNode)
    }

    $showBm = $xmlfile.SelectSingleNode("/ExplorerPlusPlus/Settings/Setting[@name='ShowBookmarksToolbar']")
    if (-not $showBm) {
        $showBm = $xmlfile.CreateElement("Setting")
        [void]$showBm.SetAttribute("name", "ShowBookmarksToolbar")
        $showBm.InnerText = "yes"
        [void]$settingsNode.AppendChild($showBm)
        Write-Verbose 'Enabled the Explorer++ bookmarks toolbar.'
    } else {
        if ($showBm.InnerText -ne "yes") {
            $showBm.InnerText = "yes"
            Write-Verbose 'Enabled the Explorer++ bookmarks toolbar.'
        }
    }

    # -----------------------------
    # Ensure Bookmarksv2 + BookmarksToolbar node exists
    # -----------------------------
    $bmRoot = $xmlfile.SelectSingleNode("/ExplorerPlusPlus/Bookmarksv2")
    if (-not $bmRoot) {
        $bmRoot = $xmlfile.CreateElement("Bookmarksv2")
        [void]$xmlfile.ExplorerPlusPlus.AppendChild($bmRoot)
    }

    $toolbarNode = $xmlfile.SelectSingleNode("/ExplorerPlusPlus/Bookmarksv2/PermanentItem[@name='BookmarksToolbar']")
    if (-not $toolbarNode) {
        $toolbarNode = $xmlfile.CreateElement("PermanentItem")
        [void]$toolbarNode.SetAttribute("name", "BookmarksToolbar")
        # Minimal timestamps (Explorer++ seems fine with any ints; keeping your style)
        [void]$toolbarNode.SetAttribute("DateCreatedLow", "3561811627")
        [void]$toolbarNode.SetAttribute("DateCreatedHigh", "3561811627")
        [void]$toolbarNode.SetAttribute("DateModifiedLow", "3561811627")
        [void]$toolbarNode.SetAttribute("DateModifiedHigh", "3561811627")
        [void]$bmRoot.AppendChild($toolbarNode)
        Write-Verbose 'Created the Explorer++ bookmarks toolbar container.'
    }

    # -----------------------------
    # Delete existing bookmarks ONLY under BookmarksToolbar
    # -----------------------------
    Write-Verbose 'Replacing bookmarks in the Explorer++ bookmarks toolbar.'
    $existing = $toolbarNode.SelectNodes("./Bookmark")
    foreach ($node in @($existing)) {
        [void]$toolbarNode.RemoveChild($node)
    }

    # -----------------------------
    # Add new bookmarks grouped by host
    # -----------------------------
    $counteruncstats = 0
    $counterhosts    = 0

    # We'll keep folder "name" indexes stable per host, and bookmark "name" indexes per folder
    $hostFolders = @{}  # server => folderNode
    $hostCounters = @{} # server => nextBookmarkIndex

    foreach ($element in $objects.unc) {

        if ([string]::IsNullOrWhiteSpace($element)) { continue }

        # Isolate Server: \\server\share\...
        $server = $null
        if ($element -match '^\\\\([^\\]+)\\') {
            $server = $Matches[1]
        } else {
            # If it's not a UNC, just bucket it under "(local/other)"
            $server = "(other)"
        }

        if (-not $hostFolders.ContainsKey($server)) {
            # Create folder bookmark (Type=0) under BookmarksToolbar
            $folder = $xmlfile.CreateElement("Bookmark")
            [void]$folder.SetAttribute("name", [string]$counterhosts)
            [void]$folder.SetAttribute("Type", "0")
            [void]$folder.SetAttribute("GUID", ([guid]::NewGuid().ToString()))
            [void]$folder.SetAttribute("ItemName", $server)
            [void]$folder.SetAttribute("DateCreatedLow", "3561811627")
            [void]$folder.SetAttribute("DateCreatedHigh", "3561811627")
            [void]$folder.SetAttribute("DateModifiedLow", "3561811627")
            [void]$folder.SetAttribute("DateModifiedHigh", "3561811627")

            [void]$toolbarNode.AppendChild($folder)

            $hostFolders[$server]  = $folder
            $hostCounters[$server] = 0
            $counterhosts++
        }

        # Add the actual bookmark (Type=1) inside the server folder
        $folderNode = $hostFolders[$server]
        $idx = [int]$hostCounters[$server]

        $bm = $xmlfile.CreateElement("Bookmark")
        [void]$bm.SetAttribute("name", [string]$idx)
        [void]$bm.SetAttribute("Type", "1")
        [void]$bm.SetAttribute("GUID", ([guid]::NewGuid().ToString()))
        [void]$bm.SetAttribute("ItemName", $element)
        [void]$bm.SetAttribute("Location", $element)
        [void]$bm.SetAttribute("DateCreatedLow", "3561811627")
        [void]$bm.SetAttribute("DateCreatedHigh", "3561811627")
        [void]$bm.SetAttribute("DateModifiedLow", "3561811627")
        [void]$bm.SetAttribute("DateModifiedHigh", "3561811627")

        [void]$folderNode.AppendChild($bm)

        $hostCounters[$server] = $idx + 1
        $counteruncstats++
    }

    # -----------------------------
    # Save
    # -----------------------------
    try {
        $xmlfile.Save($configPath)
        Write-Verbose "Saved $counteruncstats bookmarks across $counterhosts hosts: $configPath"
    } catch {
        throw "Failed to save Explorer++ config: $($_.Exception.Message)"
    }
}


# Function to export as CSV
function exportcsv($object ,$name){
	# The parsed objects already hold exactly the export columns, in order
	$object | Export-Csv -LiteralPath "$($outputname)_loot_$($name).csv" -Encoding UTF8 @csvTypeParam
	Add-ReportFile "$($outputname)_loot_$($name).csv" 'CSV'
}

# Function to export as TXT
function exporttxt($object ,$name){
	$object | Format-Table severity,rule,keyword,modified,extension,unc,content -AutoSize | Out-String -Width 10000 | Out-File -LiteralPath "$($outputname)_loot_$($name).txt" -Encoding UTF8
	Add-ReportFile "$($outputname)_loot_$($name).txt" 'TXT'
}

# Function to export as JSON
function exportjson($object ,$name){
	# -InputObject @(...) keeps a JSON array even for a single finding (piping one object gives {...})
	ConvertTo-Json -InputObject @($object) -Depth 50 | Out-File -LiteralPath "$($outputname)_loot_$($name).json" -Encoding UTF8
	Add-ReportFile "$($outputname)_loot_$($name).json" 'JSON'
}

# Function to export as HTML
function exporthtml($object ,$name){

# ---------------- JS: data-driven table with pagination ----------------
$Header = @'
<meta charset="utf-8">
<script>
  document.addEventListener("DOMContentLoaded", () => {
    // ----------------------------
    // Data bootstrap
    // ----------------------------
    const dataEl = document.getElementById("loot-data");
    if (!dataEl) {
      console.error("loot-data element not found");
      return;
    }
    const data = JSON.parse(dataEl.textContent);

    // ----------------------------
    // Report identity + storage keys
    // ----------------------------
    function getReportSha256() {
      const el = document.getElementById("report-sha256");
      const sha = (el ? el.textContent : "").trim();
      return sha || "";
    }

    function getCurrentFileName() {
      const path = window.location.pathname;
      return path.substring(path.lastIndexOf("/") + 1);
    }

    // Marks (flagged/done) are shared by every report made from the same Snaffler file:
    // the full, split and re-sorted reports all use this key and the rows' stable ids.
    function getMarksKey() {
      const sha = getReportSha256();
      return sha
        ? `snaffler_marks::sha256::${sha}`
        : `snaffler_marks::file::${getCurrentFileName()}`;
    }

    // ----------------------------
    // Column visibility
    // ----------------------------
    // Table order and the table's own header names
    const COLS = [
      { key: "check", label: "\u2605", hint: "flag" },
      { key: "done", label: "\u2713", hint: "reviewed" },
      { key: "severity", label: "severity" },
      { key: "rule", label: "rule" },
      { key: "keyword", label: "keyword" },
      { key: "modified", label: "modified" },
      { key: "unc", label: "unc" },
      { key: "extension", label: "extension" },
      { key: "actions", label: "actions" },
      { key: "content", label: "content" }
    ];

    // The choice is one setting for all reports. Older versions saved it per report: such a
    // choice is still used until a default is saved, then it is removed.
    const COLS_DEFAULT_KEY = "snaffler_cols::default";
    function getColsKey() {
      const sha = getReportSha256();
      return sha ? `snaffler_cols::${sha}` : `snaffler_cols::${getCurrentFileName()}`;
    }

    const allCols = () => new Set(COLS.map(c => c.key));
    let visibleCols = allCols();

    // A saved choice, or null if missing/unreadable/empty (an empty table is never restored)
    function readCols(key) {
      try {
        const arr = JSON.parse(localStorage.getItem(key) || "null");
        if (!Array.isArray(arr)) return null;
        const known = arr.filter(k => COLS.some(c => c.key === k));
        return known.length ? new Set(known) : null;
      } catch { return null; }
    }

    function loadCols() {
      visibleCols = readCols(COLS_DEFAULT_KEY) || readCols(getColsKey()) || allCols();
    }

    function saveCols() {
      try {
        localStorage.setItem(COLS_DEFAULT_KEY, JSON.stringify(Array.from(visibleCols)));
        localStorage.removeItem(getColsKey());
      } catch {}
    }

    function applyColsToTable() {
      const t = document.getElementById("loot-table");
      if (!t) return;

      // remove any previous hide-col-* classes
      t.className = t.className
        .split(/\s+/)
        .filter(c => c && !c.startsWith("hide-col-"))
        .join(" ");

      // add hide classes for columns NOT in visibleCols
      for (const c of COLS) {
        if (!visibleCols.has(c.key)) t.classList.add(`hide-col-${c.key}`);
      }
    }

    // ----------------------------
    // Progress persistence (check/done)
    // ----------------------------
    // Stored as two bit arrays indexed by the row's stable id (set by the parser), base64-encoded:
    // { v: 2, check: "<base64>", done: "<base64>" }. About 25 KB for 100k findings, however many
    // are marked. Reports from older parser versions stored row positions under
    // "snaffler_progress::..." keys; those are left untouched so old report files keep their
    // marks (positions can't be mapped to ids reliably).
    let progressSaveTimer = null;
    const dirtyRows = new Set(); // row indexes changed since the last save

    function warnBrowserSaving(error) {
      console.warn("Browser saving unavailable:", error);
      const warning = document.getElementById("browser-save-warning");
      warning.textContent = "Browser saving is unavailable. Use Progress > Export progress to keep your changes.";
      warning.hidden = false;
    }

    function rowId(i) {
      const id = data[i].id;
      return (Number.isInteger(id) && id >= 0) ? id : i;
    }

    function base64ToBytes(b64) {
      const bin = atob(b64 || "");
      const bytes = new Uint8Array(bin.length);
      for (let k = 0; k < bin.length; k++) bytes[k] = bin.charCodeAt(k);
      return bytes;
    }

    function bytesToBase64(bytes) {
      let bin = "";
      for (let k = 0; k < bytes.length; k += 0x8000) {
        bin += String.fromCharCode.apply(null, bytes.subarray(k, k + 0x8000));
      }
      return btoa(bin);
    }

    function getBit(bytes, id) {
      return (id >> 3) < bytes.length && ((bytes[id >> 3] >> (id & 7)) & 1) === 1;
    }

    function setBit(bytes, id, on) {
      if (on) bytes[id >> 3] |= (1 << (id & 7));
      else bytes[id >> 3] &= ~(1 << (id & 7));
    }

    // Marks as currently stored (possibly written by another report of the same input)
    function readStoredMarks() {
      const empty = { check: new Uint8Array(0), done: new Uint8Array(0), readable: true };
      let raw;
      try { raw = localStorage.getItem(getMarksKey()); }
      catch (e) {
        warnBrowserSaving(e);
        return { ...empty, readable: false };
      }
      try {
        const saved = JSON.parse(raw || "null");
        if (saved && saved.v === 2) {
          return { check: base64ToBytes(saved.check), done: base64ToBytes(saved.done) };
        }
      } catch (e) {
        console.warn("Failed to read stored marks:", e);
      }
      return empty;
    }

    function loadProgressFromLocalStorage() {
      const stored = readStoredMarks();
      for (let i = 0; i < data.length; i++) {
        const id = rowId(i);
        // Browser storage is the source of persisted marks. Missing bits are unchecked,
        // including rows whose two marks have both been explicitly cleared.
        data[i].check = getBit(stored.check, id);
        data[i].done = getBit(stored.done, id);
      }
    }

    function saveProgressNow() {
      clearTimeout(progressSaveTimer);
      if (!dirtyRows.size) return;
      try {
        // Re-read and change only the rows edited here, so marks set in other reports
        // of the same input (e.g. open in another tab) are kept
        const stored = readStoredMarks();
        if (stored.readable === false) return; // Cannot safely merge marks without reading them.
        let maxId = 0;
        for (const i of dirtyRows) maxId = Math.max(maxId, rowId(i));
        const size = Math.max(stored.check.length, stored.done.length, (maxId >> 3) + 1);
        const check = new Uint8Array(size); check.set(stored.check);
        const done = new Uint8Array(size); done.set(stored.done);

        for (const i of dirtyRows) {
          setBit(check, rowId(i), !!data[i].check);
          setBit(done, rowId(i), !!data[i].done);
        }

        localStorage.setItem(getMarksKey(), JSON.stringify({ v: 2, check: bytesToBase64(check), done: bytesToBase64(done) }));
        dirtyRows.clear();
        document.getElementById("browser-save-warning").hidden = true;
      } catch (e) {
        warnBrowserSaving(e);
      }
    }

    // Remember which rows changed and save shortly after (batches quick successive changes)
    function queueSaveMarks(rowIndexes) {
      for (const i of rowIndexes) dirtyRows.add(i);
      syncFacetMarks(rowIndexes);
      clearTimeout(progressSaveTimer);
      progressSaveTimer = setTimeout(saveProgressNow, 150);
    }

    // Don't lose a change made just before the tab is closed
    window.addEventListener("pagehide", saveProgressNow);

    function resetProgressForThisReport() {
      // Only this report's rows: other reports of the same input share the stored marks
      for (let i = 0; i < data.length; i++) {
        data[i].check = false;
        data[i].done = false;
        dirtyRows.add(i);
      }
      saveProgressNow();
      lastBulk = null;
      syncFacetMarks(null);

      // refresh UI
      page = 1;
      applyAll();
    }

    // ----------------------------
    // Small UI helpers
    // ----------------------------
    function flashCopied(btn) {
      if (!btn) return;

      const ico = btn.querySelector(".ico");
      if (!ico) return;

      if (!btn.dataset.orig) btn.dataset.orig = ico.textContent;

      ico.textContent = "\u2705";
      btn.classList.add("copied", "show-tip");

      clearTimeout(btn._copiedTimer);
      btn._copiedTimer = setTimeout(() => {
        ico.textContent = btn.dataset.orig;
        btn.classList.remove("copied", "show-tip");
      }, 800);
    }

    // faster compares than localeCompare on every call
    const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: "base" });

    function toTime(s) {
      if (!s) return 0;
      const iso = String(s).replace(" ", "T");
      const t = Date.parse(iso);
      return Number.isFinite(t) ? t : 0;
    }

    // ----------------------------
    // State
    // ----------------------------
    const severityOrder = { Black: 0, Red: 1, Yellow: 2, Green: 3 };

    // Default order: severity groups (Black first), newest modified first within each group.
    // Clicking a column header sorts by that column only (click again to reverse).
    const DEFAULT_SORT = { col: "modified", dir: "desc", severityPrimary: true };
    let sortCol = DEFAULT_SORT.col;
    let sortDir = DEFAULT_SORT.dir;
    let severityPrimary = DEFAULT_SORT.severityPrimary;

    let page = 1;
    let pageSize = parseInt(document.getElementById("pageSize").value, 10);
    let searchQ = "";
    let searchTimer = null;
    let actionsWired = false;

    // Filters
    let selectedSeverities = new Set(["Black", "Red", "Yellow", "Green"]);
    let selectedYears = null; // Set, built from data
    let selectedExtensions = null; // Set, built from data
    let filterCheckOnly = false;
    let filterHideDone = false;
    let filterControls = null; // set by buildFilterMenu (the Hosts overview uses showOnlyShares)

    const DEFAULT_SEVERITIES = ["Black", "Red", "Yellow", "Green"];
    let view = []; // indexes into data[]

    // ----------------------------
    // Per-row sort/filter keys (computed once; data[] itself stays unchanged)
    // ----------------------------
    const rowCount = data.length;
    const rowTime = new Float64Array(rowCount);   // modified as epoch ms
    const rowSevRank = new Uint16Array(rowCount); // Black=0 .. Green=3, unknown=999
    const rowYear = new Array(rowCount);          // "2024" or "(unknown)"
    const rowExtKey = new Array(rowCount);        // lower-case extension or "(no ext)"
    const facetYearKeys = [], facetExtensionKeys = [];
    const facetYearIds = new Map(), facetExtensionIds = new Map();
    const facetYearRows = new Uint32Array(rowCount), facetExtensionRows = new Uint32Array(rowCount);

    for (let i = 0; i < rowCount; i++) {
      const r = data[i];
      rowTime[i] = toTime(r.modified);
      rowSevRank[i] = severityOrder[normSeverity(r.severity)] ?? 999;
      rowYear[i] = getYear(r.modified);
      const e = (r.extension || "").toLowerCase().trim();
      rowExtKey[i] = e ? e : "(no ext)";
      if (!facetYearIds.has(rowYear[i])) {
        facetYearIds.set(rowYear[i], facetYearKeys.length);
        facetYearKeys.push(rowYear[i]);
      }
      if (!facetExtensionIds.has(rowExtKey[i])) {
        facetExtensionIds.set(rowExtKey[i], facetExtensionKeys.length);
        facetExtensionKeys.push(rowExtKey[i]);
      }
      facetYearRows[i] = facetYearIds.get(rowYear[i]);
      facetExtensionRows[i] = facetExtensionIds.get(rowExtKey[i]);
    }

    // Share (\\host\share) per row as a numeric id. Keys are lower-case because Windows host
    // and share names are case-insensitive; the label keeps the first spelling seen.
    const shares = [];                 // id -> { key, label, count }
    const shareIdByKey = new Map();    // lower-case \\host\share -> id
    const shareIdByPrefix = new Map(); // exact spelling -> id (repeats skip lower-casing)
    const rowShareId = new Uint32Array(rowCount);
    for (let i = 0; i < rowCount; i++) {
      const unc = data[i].unc || "";

      // \\host\share = everything before the 4th backslash (host and share must be non-empty)
      let end = -1;
      if (unc.startsWith("\\\\")) {
        const hostEnd = unc.indexOf("\\", 2);
        if (hostEnd > 2) {
          end = unc.indexOf("\\", hostEnd + 1);
          if (end === -1) end = unc.length;
          if (end === hostEnd + 1) end = -1;
        }
      }
      const prefix = end > 0 ? unc.slice(0, end) : "(other)";

      let id = shareIdByPrefix.get(prefix);
      if (id === undefined) {
        const key = prefix.toLowerCase();
        id = shareIdByKey.get(key);
        if (id === undefined) {
          id = shares.length;
          shareIdByKey.set(key, id);
          shares.push({ key, label: prefix, count: 0 });
        }
        shareIdByPrefix.set(prefix, id);
      }
      shares[id].count++;
      rowShareId[i] = id;
    }
    const shareEnabled = new Uint8Array(shares.length).fill(1); // share filter: 1 = shown

    // Lower-case search text per row; built on the first search (it copies all content)
    let rowSearchText = null;
    function getSearchText() {
      if (!rowSearchText) {
        rowSearchText = data.map(r => `${r.unc || ""} ${r.rule || ""} ${r.keyword || ""} ${r.content || ""}`.toLowerCase());
      }
      return rowSearchText;
    }

    // Dynamic filter counts run separately from table filtering/sorting.
    // Numeric columns are transferred once; search text is sent lazily in small chunks.
    const facetTargets = {
      severity: new Map(), year: new Map(), extension: new Map(), share: new Map(), status: new Map()
    };
    const facetNumberFormat = new Intl.NumberFormat();
    let facetWorker = null, facetWorkerUrl = null, facetWorkerReady = false, facetUnavailable = false;
    let facetRevision = 0, facetMarksRevision = 0, facetLastRequest = null, facetCounts = null;
    let facetTextOffset = 0, facetTextInFlight = false, facetTextTimer = null;

    function facetCountWorkerMain() {
      let columns = null, texts = null, textsReady = false, pending = null, job = null, scheduled = false;
      const tasks = new MessageChannel();
      tasks.port1.onmessage = step;
      function schedule() {
        if (!scheduled) {
          scheduled = true;
          tasks.port2.postMessage(null);
        }
      }
      function step() {
        scheduled = false;
        if (!columns || !pending || (pending.query && !textsReady)) return;
        if (!job) {
          job = {
            request: pending, offset: 0,
            counts: {
              severity: new Uint32Array(4), year: new Uint32Array(columns.yearCount),
              extension: new Uint32Array(columns.extensionCount), share: new Uint32Array(columns.shareCount),
              status: new Uint32Array(2)
            }
          };
        }
        const request = job.request, counts = job.counts;
        const end = Math.min(job.offset + 32768, columns.flags.length);
        for (let i = job.offset; i < end; i++) {
          const severity = columns.severity[i], year = columns.year[i], extension = columns.extension[i];
          const share = columns.share[i], flags = columns.flags[i];
          let fail = 0;
          if (!request.severity[severity]) fail |= 1;
          if (!request.year[year]) fail |= 2;
          if (!request.extension[extension]) fail |= 4;
          if (!request.share[share]) fail |= 8;
          if ((request.flaggedOnly && !(flags & 1)) || (request.hideReviewed && (flags & 2))) fail |= 16;
          // No single self-excluding facet can rescue a row that fails two groups.
          if (fail && (fail & (fail - 1))) continue;
          if (request.query && !texts[i].includes(request.query)) continue;
          if (!(fail & ~1) && severity < 4) counts.severity[severity]++;
          if (!(fail & ~2)) counts.year[year]++;
          if (!(fail & ~4)) counts.extension[extension]++;
          if (!(fail & ~8)) counts.share[share]++;
          if (!(fail & 15)) {
            if (flags & 1) counts.status[0]++;
            if (flags & 2) counts.status[1]++;
          }
        }
        job.offset = end;
        if (end < columns.flags.length) {
          schedule(); // Yield so newer filters or review marks can cancel this calculation.
        } else {
          const revision = request.revision;
          job = null;
          pending = null;
          postMessage({ type: "counts", revision, counts }, Object.values(counts).map(a => a.buffer));
        }
      }
      onmessage = function(event) {
        const message = event.data;
        if (message.type === "init") {
          columns = message.columns;
          textsReady = columns.flags.length === 0;
          postMessage({ type: "ready" });
        } else if (message.type === "request") {
          pending = message;
          job = null;
          schedule();
        } else if (message.type === "cancel") {
          pending = null;
          job = null;
        } else if (message.type === "marks") {
          pending = null;
          job = null;
          if (message.reset) columns.flags.fill(0);
          else for (let p = 0; p < message.changes.length; p += 2) {
            columns.flags[message.changes[p]] = message.changes[p + 1];
          }
        } else if (message.type === "texts") {
          if (!texts) texts = new Array(columns.flags.length);
          for (let i = 0; i < message.texts.length; i++) texts[message.start + i] = message.texts[i];
          textsReady = message.end === columns.flags.length;
          postMessage({ type: "texts-accepted", end: message.end });
          if (textsReady) schedule();
        }
      };
    }

    function setFacetStatus(state) {
      const status = document.getElementById("facet-count-status");
      if (!status) return;
      status.dataset.state = state;
      const text = state === "updating" ? "Updating counts\u2026" : state === "unavailable" ? "Counts unavailable" : "";
      if (status.textContent !== text) status.textContent = text;
      status.title = state === "unavailable" ? "This browser could not calculate filter counts. Filtering is still available." : "";
      document.getElementById("filter-menu").setAttribute("aria-busy", state === "updating" ? "true" : "false");
    }

    function paintFacetTarget(group, key, target) {
      const value = facetCounts ? facetCounts[group][key] : null;
      const text = value === null ? (facetUnavailable ? "(\u2014)" : "(\u2026)") : "(" + facetNumberFormat.format(value) + ")";
      if (target.node.textContent !== text) target.node.textContent = text;
      target.label.classList.toggle("facet-zero", value === 0);
    }

    function addFacetCount(label, group, key, node) {
      node = node || document.createElement("span");
      node.classList.add("facet-count");
      node.dataset.facet = group;
      node.dataset.key = String(key);
      node.title = group === "status"
        ? "Matching findings, ignoring both status filters."
        : "Matching findings, ignoring selections in this filter group.";
      if (!node.parentNode) label.appendChild(node);
      const target = { node, label };
      facetTargets[group].set(key, target);
      paintFacetTarget(group, key, target);
    }

    function disableFacetCounts(error) {
      console.warn("Filter counts unavailable:", error);
      if (facetWorker) facetWorker.terminate();
      if (facetWorkerUrl) URL.revokeObjectURL(facetWorkerUrl);
      facetWorker = null;
      facetWorkerUrl = null;
      facetUnavailable = true;
      facetCounts = null;
      clearTimeout(facetTextTimer);
      for (const [group, targets] of Object.entries(facetTargets)) {
        for (const [key, target] of targets) paintFacetTarget(group, key, target);
      }
      setFacetStatus("unavailable");
    }

    function startFacetWorker() {
      try {
        const blob = new Blob(["(" + facetCountWorkerMain.toString() + ")()"], { type: "text/javascript" });
        facetWorkerUrl = URL.createObjectURL(blob);
        facetWorker = new Worker(facetWorkerUrl);
        facetWorker.onerror = event => { event.preventDefault(); disableFacetCounts(event.message); };
        facetWorker.onmessageerror = () => disableFacetCounts("Could not read the worker response.");
        facetWorker.onmessage = event => {
          if (facetUnavailable) return;
          const message = event.data;
          if (message.type === "ready") {
            facetWorkerReady = true;
            URL.revokeObjectURL(facetWorkerUrl);
            facetWorkerUrl = null;
            pumpFacetSearchText();
          } else if (message.type === "texts-accepted") {
            facetTextOffset = message.end;
            facetTextInFlight = false;
            pumpFacetSearchText();
          } else if (message.type === "counts" && message.revision === facetRevision) {
            facetCounts = message.counts;
            for (const [group, targets] of Object.entries(facetTargets)) {
              for (const [key, target] of targets) paintFacetTarget(group, key, target);
            }
            setFacetStatus("ready");
          }
        };
        const severity = new Uint16Array(rowCount), flags = new Uint8Array(rowCount);
        for (let i = 0; i < rowCount; i++) {
          // Match table filtering exactly, including unknown/noncanonical severities.
          const rank = DEFAULT_SEVERITIES.indexOf(data[i].severity);
          severity[i] = rank < 0 ? 4 : rank;
          flags[i] = (data[i].check ? 1 : 0) | (data[i].done ? 2 : 0);
        }
        const share = rowShareId.slice();
        facetWorker.postMessage({
          type: "init", columns: {
            severity, flags, share, year: facetYearRows, extension: facetExtensionRows,
            yearCount: facetYearKeys.length, extensionCount: facetExtensionKeys.length, shareCount: shares.length
          }
        }, [severity.buffer, flags.buffer, share.buffer, facetYearRows.buffer, facetExtensionRows.buffer]);
        return true;
      } catch (error) {
        disableFacetCounts(error);
        return false;
      }
    }

    function pumpFacetSearchText() {
      if (!facetWorkerReady || facetUnavailable || facetTextInFlight || facetTextTimer !== null ||
          facetTextOffset >= rowCount || !facetLastRequest || !facetLastRequest.query) return;
      facetTextTimer = setTimeout(() => {
        facetTextTimer = null;
        if (facetUnavailable || !facetLastRequest || !facetLastRequest.query) return;
        const source = getSearchText(), start = facetTextOffset;
        let end = start, characters = 0;
        // Bound each structured clone; acknowledge it before sending another chunk.
        do { characters += source[end++].length; }
        while (end < rowCount && end - start < 2048 && characters < 262144);
        try {
          facetTextInFlight = true;
          facetWorker.postMessage({ type: "texts", start, end, texts: source.slice(start, end) });
        } catch (error) { disableFacetCounts(error); }
      }, 0);
    }

    function invalidateFacetCounts() {
      facetRevision++;
      facetLastRequest = null;
      if (facetWorker) {
        try { facetWorker.postMessage({ type: "cancel" }); }
        catch (error) { disableFacetCounts(error); }
      }
      if (!facetUnavailable) setFacetStatus("updating");
    }

    function syncFacetMarks(rowIndexes) {
      facetMarksRevision++;
      if (!facetWorker || facetUnavailable) return; // Initial flags will include these changes.
      try {
        if (rowIndexes === null) facetWorker.postMessage({ type: "marks", reset: true });
        else {
          const changes = new Uint32Array(rowIndexes.length * 2);
          let p = 0;
          for (const i of rowIndexes) {
            changes[p++] = i;
            changes[p++] = (data[i].check ? 1 : 0) | (data[i].done ? 2 : 0);
          }
          facetWorker.postMessage({ type: "marks", changes }, [changes.buffer]);
        }
      } catch (error) { disableFacetCounts(error); }
    }

    function requestFacetCounts() {
      if (facetUnavailable) return;
      if (!facetWorker && !startFacetWorker()) return;
      const enabled = (keys, selected) => Uint8Array.from(keys, key => !selected || selected.has(key) ? 1 : 0);
      const request = {
        type: "request", severity: enabled(DEFAULT_SEVERITIES, selectedSeverities),
        year: enabled(facetYearKeys, selectedYears), extension: enabled(facetExtensionKeys, selectedExtensions),
        share: shareEnabled.slice(), query: searchQ, flaggedOnly: filterCheckOnly, hideReviewed: filterHideDone,
        marksRevision: facetMarksRevision
      };
      const previous = facetLastRequest;
      if (previous && previous.query === request.query && previous.flaggedOnly === request.flaggedOnly &&
          previous.hideReviewed === request.hideReviewed && previous.marksRevision === request.marksRevision &&
          ["severity", "year", "extension", "share"].every(group =>
            request[group].every((value, i) => value === previous[group][i]))) return;
      request.revision = ++facetRevision;
      facetLastRequest = request;
      setFacetStatus("updating");
      try {
        facetWorker.postMessage(request);
        pumpFacetSearchText();
      } catch (error) { disableFacetCounts(error); }
    }

    // Text columns: rank every row once per column (collator order, equal values share a rank),
    // so later sorts compare integers instead of calling the collator.
    const columnRankCache = new Map();
    function getColumnRanks(col) {
      let ranks = columnRankCache.get(col);
      if (ranks) return ranks;

      const values = data.map(r => (r[col] ?? "").toString());
      const order = Array.from({ length: rowCount }, (_, i) => i)
        .sort((a, b) => collator.compare(values[a], values[b]));

      ranks = new Uint32Array(rowCount);
      let rank = 0;
      for (let k = 0; k < rowCount; k++) {
        if (k > 0 && collator.compare(values[order[k - 1]], values[order[k]]) !== 0) rank++;
        ranks[order[k]] = rank;
      }
      columnRankCache.set(col, ranks);
      return ranks;
    }


    // ----------------------------
    // Readable content toggle
    // ----------------------------
    const READABLE_KEY = (() => {
      const sha = getReportSha256();
      return sha ? `snaffler_readable::${sha}` : `snaffler_readable::${getCurrentFileName()}`;
    })();

    let readableMode = false;


    // ----------------------------
    // Theme
    // ----------------------------
    const THEME_KEY = "snaffler_theme";

    function applyTheme(theme) {
      const t = (theme === "light") ? "light" : "dark";
      document.documentElement.setAttribute("data-theme", t);
      try { localStorage.setItem(THEME_KEY, t); } catch (e) { warnBrowserSaving(e); }

      // update button label if it exists
      const btn = document.getElementById("theme-toggle");
      if (btn) btn.textContent = (t === "dark") ? "Light mode" : "Dark mode";
    }

    function initTheme() {
      let saved;
      try { saved = localStorage.getItem(THEME_KEY); } catch (e) { warnBrowserSaving(e); }
      applyTheme(saved || "dark");
    }

    // ----------------------------
    // Data helpers
    // ----------------------------
    function getYear(modified) {
      const s = String(modified ?? "");
      const m = s.match(/(19|20)\d{2}/);
      return m ? m[0] : "(unknown)";
    }

    function normSeverity(s) {
      const x = String(s ?? "").trim().toLowerCase();
      if (x === "black") return "Black";
      if (x === "red") return "Red";
      if (x === "yellow") return "Yellow";
      if (x === "green") return "Green";
      return "";
    }

    function escapeHtml(s) {
      return String(s ?? "")
        .replaceAll("&", "&amp;")
        .replaceAll("<", "&lt;")
        .replaceAll(">", "&gt;")
        .replaceAll('"', "&quot;")
        .replaceAll("'", "&#39;");
    }

    function applyReadableMode(on) {
      readableMode = !!on;
      document.documentElement.classList.toggle("readable-on", readableMode);

      // Toggle button: highlighted while on (CSS uses aria-pressed)
      const btn = document.getElementById("toggle-readable");
      if (btn) btn.setAttribute("aria-pressed", String(readableMode));

      try { localStorage.setItem(READABLE_KEY, readableMode ? "1" : "0"); } catch {}
    }

    function initReadableMode() {
      try {
        const raw = localStorage.getItem(READABLE_KEY);
        applyReadableMode(raw === "1");
      } catch {
        applyReadableMode(false);
      }
    }

    // Function to unescape snaffler preview text
    function makeReadablePreviewText(input) {
      let s = String(input ?? "");
      if (!s) return "";

      // 1) Normalize PowerShell line-continuation + escaped newline: `\r\n  -> \n
      s = s.replace(/`\r\n/g, "\n");

      // 2) Convert escaped newlines into real newlines
      s = s.replace(/\\r\\n/g, "\n");
      s = s.replace(/\\n/g, "\n");

      // 3) Convert escaped tabs to real tabs
      s = s.replace(/\\t/g, "\t");

      // 4) Convert escaped spaces "\ " to real spaces
      s = s.replace(/\\ /g, " ");

      // unescape common "backslash-escaped" punctuation: \$ \. \{ \} \( \) etc.
      s = s.replace(/\\([#$.{},()[\]|+*?^=!<>:;'"`-])/g, "$1");

      // unescape double-backslashes to single backslash (\\ -> \)
      s = s.replace(/\\\\/g, "\\");

      // 5) Merge multiple newlines into a single newline
      s = s.replace(/\n{2,}/g, "\n");

      return s;
    }

    
    function highlightKeyword(content, keyword) {
      const safe = escapeHtml(content);
      if (!keyword) return safe;
      const k = String(keyword).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      const re = new RegExp(`(${k})`, "gi");
      return safe.replace(re, `<span style="color:red;">$1</span>`);
    }

    function highlightSearchEscaped(escapedText, query) {
      // escapedText MUST already be escaped via escapeHtml()
      const q = String(query || "").trim();
      if (!q) return escapedText;

      const tokens = q.toLowerCase().split(/\s+/).filter(t => t.length >= 2);
      if (!tokens.length) return escapedText;

      let out = escapedText;
      for (const tok of tokens) {
        const re = new RegExp(`(${tok.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")})`, "gi");
        out = out.replace(re, `<mark class="hit">$1</mark>`);
      }
      return out;
    }

    function parentOfUNC(unc) {
      if (!unc) return "";
      const p = unc.lastIndexOf("\\");
      return p > 1 ? unc.slice(0, p) : unc;
    }

    function fileUrlFromUNC(unc) {
      const path = String(unc ?? "");
      if (!/^\\\\[^\\]+\\[^\\]+/.test(path)) return "";
      return "file://" + path.slice(2).split("\\").map(encodeURIComponent).join("/");
    }

    // ----------------------------
    // Actions column + clipboard helpers
    // ----------------------------
    function fallbackCopy(text) {
      const ta = document.createElement("textarea");
      ta.value = text;
      ta.setAttribute("readonly", "");
      ta.style.position = "fixed";
      ta.style.top = "-9999px";
      document.body.appendChild(ta);
      ta.select();
      try { document.execCommand("copy"); } catch {}
      document.body.removeChild(ta);
    }

    function copyToClipboard(text) {
      const t = String(text || "");
      if (!t) return;

      // Modern clipboard API (works in secure contexts; file:// may vary)
      if (navigator.clipboard) {
        navigator.clipboard.writeText(t).catch(() => fallbackCopy(t));
      } else {
        fallbackCopy(t);
      }
    }

    function openLink(unc) {
      const parent = fileUrlFromUNC(parentOfUNC(unc));
      if (!parent) return "";
      return `<a class="act act-open"
                target="_blank"
                 href="${parent}/"
                title="Open folder"
                aria-label="Open folder">
                &#x1F4C2;
              </a>`;
    }

    function saveLink(unc) {
      const u = fileUrlFromUNC(unc);
      if (!u) return "";
      return `<a class="act act-save"
                target="_blank"
                 href="${u}"
                download
                title="Save file"
                aria-label="Save file">
                &#x1F4BE;
              </a>`;
    }

    function actionsHtml(unc) {
      const u = String(unc || "");
      const parent = parentOfUNC(u);

      const uAttr = escapeHtml(u);
      const pAttr = escapeHtml(parent);

      return `
        <div class="row-actions" data-unc="${uAttr}" data-parent="${pAttr}">
          <button class="act act-copy-unc" type="button" title="Copy UNC">
            <span class="ico">&#x1F4CB;</span><span class="tip">Copied</span>
          </button>
          <button class="act act-copy-parent" type="button" title="Copy parent UNC">
            <span class="ico">&#x1F4DD;</span><span class="tip">Copied</span>
          </button>
          ${openLink(u)}
          ${saveLink(u)}
        </div>
      `;
    }

    function colorSeverityVisible() {
      document.querySelectorAll("#loot-body tr td:nth-child(3)").forEach(td => {
        // ALWAYS reset first
        td.style.backgroundColor = "";
        td.style.color = "";

        const sev = td.textContent.trim();
        switch (sev) {
          case "Black":
            td.style.backgroundColor = "#333";
            td.style.color = "white";
            break;
          case "Red":
            td.style.backgroundColor = "#d9534f";
            td.style.color = "white";
            break;
          case "Yellow":
            td.style.backgroundColor = "#CFAD01";
            td.style.color = "white";
            break;
          case "Green":
            td.style.backgroundColor = "#79C55B";
            td.style.color = "white";
            break;
        }
      });
    }

    // ----------------------------
    // Portable review progress (independent of report sorting and active filters)
    // ----------------------------
    let progressRowsById = null;

    function setProgressMessage(message, isError = false) {
      const status = document.getElementById("progress-feedback");
      status.textContent = message;
      status.dataset.state = isError ? "error" : "success";
      status.hidden = false;
    }

    function getProgressIdentity() {
      const sha = getReportSha256();
      if (!/^[a-f0-9]{64}$/i.test(sha)) {
        throw new Error("This report has no valid input fingerprint. Regenerate it to transfer progress.");
      }
      return sha.toLowerCase();
    }

    function getProgressRowsById() {
      if (!progressRowsById) {
        const rows = new Map();
        for (let i = 0; i < data.length; i++) {
          const id = data[i].id;
          // Progress files must never use row positions as a substitute for stable IDs.
          if (!Number.isSafeInteger(id) || id <= 0 || rows.has(id)) {
            throw new Error("This report has invalid finding IDs. Regenerate it to transfer progress.");
          }
          rows.set(id, i);
        }
        progressRowsById = rows;
      }
      return progressRowsById;
    }

    function buildProgressSnapshot() {
      const inputSha256 = getProgressIdentity();
      const findings = Array.from(getProgressRowsById(), ([id, i]) => ({
        id, check: !!data[i].check, done: !!data[i].done
      })).sort((a, b) => a.id - b.id);
      return { format: "snaffler-progress", version: 1, inputSha256, exportedAt: new Date().toISOString(), findings };
    }

    function exportProgress() {
      try {
        const snapshot = buildProgressSnapshot();
        const blob = new Blob([JSON.stringify(snapshot)], { type: "application/json" });
        const link = document.createElement("a");
        const url = URL.createObjectURL(blob);
        try {
          link.href = url;
          link.download = getCurrentFileName().replace(/\.html$/i, "") + "_progress.json";
          document.body.appendChild(link);
          link.click();
        } finally {
          link.remove();
          setTimeout(() => URL.revokeObjectURL(url), 2000);
        }
        setProgressMessage(`Progress download started for ${snapshot.findings.length.toLocaleString()} findings.`);
      } catch (e) { setProgressMessage(e.message, true); }
    }

    function restoreProgressSnapshot(snapshot) {
      const sha = getProgressIdentity();
      if (!snapshot || snapshot.format !== "snaffler-progress") {
        throw new Error("Choose a SnafflerParser progress JSON file.");
      }
      if (snapshot.version !== 1) throw new Error("This progress file version is not supported.");
      if (typeof snapshot.inputSha256 !== "string" || !/^[a-f0-9]{64}$/i.test(snapshot.inputSha256) ||
          snapshot.inputSha256.toLowerCase() !== sha) {
        throw new Error("This progress file belongs to a different Snaffler input. The input SHA256 must match.");
      }
      if (!Array.isArray(snapshot.findings)) throw new Error("The progress file has no valid findings list.");

      // Validate every record before applying any changes, including entries outside this report.
      const rows = getProgressRowsById(), seen = new Set(), changes = [];
      for (const finding of snapshot.findings) {
        if (!finding || !Number.isSafeInteger(finding.id) || finding.id <= 0 || seen.has(finding.id) ||
            typeof finding.check !== "boolean" || typeof finding.done !== "boolean") {
          throw new Error("The progress file contains invalid or duplicate finding IDs or checkbox states.");
        }
        seen.add(finding.id);
        const i = rows.get(finding.id);
        if (i !== undefined) changes.push([i, finding.check, finding.done]);
      }

      const result = { restored: changes.length, ignored: snapshot.findings.length - changes.length };
      if (!changes.length) {
        setProgressMessage("No findings in this progress file match this report. No marks were changed.");
        return result;
      }
      for (const [i, check, done] of changes) {
        data[i].check = check;
        data[i].done = done;
      }
      queueSaveMarks(changes.map(([i]) => i));
      saveProgressNow();
      lastBulk = null;
      page = 1;
      applyAll();
      setProgressMessage(`Imported progress for ${result.restored.toLocaleString()} findings.` +
        (result.ignored ? ` ${result.ignored.toLocaleString()} entries are outside this report and were ignored.` : ""));
      return result;
    }

    async function importProgressFile(file) {
      try {
        const text = await file.text();
        let snapshot;
        try { snapshot = JSON.parse(text); }
        catch { throw new Error("This file is not valid JSON. Choose a SnafflerParser progress JSON file."); }
        return restoreProgressSnapshot(snapshot);
      } catch (e) {
        setProgressMessage(e.message, true);
        return null;
      }
    }

    function wireProgressTransfer() {
      const exportBtn = document.getElementById("export-progress");
      const importBtn = document.getElementById("import-progress");
      const input = document.getElementById("progress-file");
      try { getProgressIdentity(); getProgressRowsById(); }
      catch (e) {
        exportBtn.disabled = importBtn.disabled = true;
        setProgressMessage(e.message, true);
        return;
      }
      exportBtn.addEventListener("click", exportProgress);
      importBtn.addEventListener("click", () => input.click());
      input.addEventListener("change", async () => {
        const file = input.files[0];
        if (!file) return;
        importBtn.disabled = true;
        try { await importProgressFile(file); }
        finally { input.value = ""; importBtn.disabled = false; }
      });
    }

    // ----------------------------
    // Export the table (toolbar Export menu): the rows matching the filters, in the table's order,
    // with the visible columns, as CSV / TSV / JSON, or their UNC paths as TXT
    // ----------------------------
    // Text file download (also used by the Hosts overview export)
    function downloadTextFile(fileName, text, type) {
      const url = URL.createObjectURL(new Blob([text], { type }));
      const link = document.createElement("a");
      try {
        link.href = url;
        link.download = fileName;
        document.body.appendChild(link);
        link.click();
      } finally {
        link.remove();
        setTimeout(() => URL.revokeObjectURL(url), 2000);
      }
    }
    const reportBaseName = () => getCurrentFileName().replace(/\.html?$/i, "") || "snaffler";

    function csvEscape(v) {
      const s = String(v ?? "");
      // Always quote; escape quotes by doubling them
      return `"${s.replace(/"/g, '""')}"`;
    }

    function buildCsvFromRows(rows) {
      // Keep stable ordering, but only include visible columns
      const cols = COLS.filter(c => visibleCols.has(c.key));

      // Map column keys to row fields (actions is UI-only)
      const headers = cols
        .filter(c => c.key !== "actions")
        .map(c => c.key);

      let csv = headers.join(",") + "\r\n";

      for (const r of rows) {
        const line = headers.map(k => {
          if (k === "check") return csvEscape(r.check ? 1 : 0);
          if (k === "done") return csvEscape(r.done ? 1 : 0);
          return csvEscape(r[k]);
        }).join(",");
        csv += line + "\r\n";
      }
      return csv;
    }

    // CSV keeps its format (every value quoted, CRLF). TSV / JSON use the same columns (flag and
    // reviewed: 1/0 in TSV, true/false in JSON); TXT lists the UNC paths, each path once.
    const TABLE_EXPORT_FORMATS = {
      csv:  { ext: "csv",  type: "text/csv;charset=utf-8", hint: "Visible columns; flag / reviewed as 1 / 0" },
      tsv:  { ext: "tsv",  type: "text/tab-separated-values;charset=utf-8", hint: "Visible columns, tab-separated (pastes into Excel)" },
      json: { ext: "json", type: "application/json;charset=utf-8", hint: "Visible columns; one object per row" },
      txt:  { ext: "txt",  type: "text/plain;charset=utf-8", hint: "UNC paths only, one per line, each path once" }
    };
    function buildTableExport(rows, format) {
      if (format === "csv") return buildCsvFromRows(rows);
      if (format === "txt") {
        const seen = new Set();
        for (const r of rows) if (r.unc) seen.add(r.unc);
        return Array.from(seen).join("\n");
      }
      const keys = COLS.filter(c => visibleCols.has(c.key) && c.key !== "actions").map(c => c.key);
      if (format === "json") {
        const obj = r => { const o = {}; for (const k of keys) o[k] = k === "check" || k === "done" ? !!r[k] : (r[k] ?? ""); return o; };
        return rows.length ? "[\n" + rows.map(r => JSON.stringify(obj(r))).join(",\n") + "\n]" : "[]";
      }
      const cell = (r, k) => k === "check" || k === "done" ? (r[k] ? "1" : "0") : String(r[k] ?? "").replace(/[\t\r\n]+/g, " ");
      return [keys.join("\t"), ...rows.map(r => keys.map(k => cell(r, k)).join("\t"))].join("\n");
    }

    function wireTableExport() {
      const btn = document.getElementById("table-export-btn");
      const panel = document.getElementById("table-export-panel");
      if (!btn || !panel) return;
      const note = document.getElementById("table-export-note");
      const hint = document.getElementById("table-export-hint");
      const KEY = "snaffler_table_export";
      const format = () => panel.querySelector('input[name="tx-format"]:checked').value;
      try {
        const saved = localStorage.getItem(KEY);
        const input = saved && panel.querySelector(`input[name="tx-format"][value="${CSS.escape(saved)}"]`);
        if (input) input.checked = true;
      } catch {}
      const update = () => {
        const n = view.length.toLocaleString();
        note.textContent = view.length === rowCount ? `All ${n} rows, in the table's order` : `${n} rows matching the filters, in the table's order`;
        hint.textContent = TABLE_EXPORT_FORMATS[format()].hint;
      };
      btn.addEventListener("click", update); // the toolbar menu code opens and closes the panel
      panel.addEventListener("change", () => {
        try { localStorage.setItem(KEY, format()); } catch {}
        update();
      });
      for (const action of panel.querySelectorAll("[data-table-export]")) {
        action.dataset.label = action.textContent;
        action.addEventListener("click", () => {
          const f = format(), fmt = TABLE_EXPORT_FORMATS[f];
          const text = buildTableExport(view.map(i => data[i]), f);
          if (action.dataset.tableExport === "copy") {
            copyToClipboard(text);
            clearTimeout(action._flash);
            action.textContent = "Copied";
            action._flash = setTimeout(() => { action.textContent = action.dataset.label; }, 1200);
            return;
          }
          // CSV gets a UTF-8 BOM so Excel reads non-ASCII paths and content correctly
          const body = f === "csv" ? String.fromCharCode(0xFEFF) + text : text + "\n";
          downloadTextFile(`${reportBaseName()}_filtered_${view.length}${f === "txt" ? "_paths" : ""}.${fmt.ext}`, body, fmt.type);
        });
      }
    }

    // ----------------------------
    // Columns dropdown (opened and closed by the toolbar menu code)
    // Every change applies and saves at once; the last visible column cannot be hidden.
    // ----------------------------
    function wireColumnsUi() {
      const list = document.getElementById("cols-list");
      const reset = document.getElementById("cols-reset");
      if (!list) return;

      const boxes = new Map(); // column key -> checkbox
      for (const c of COLS) {
        const label = document.createElement("label");
        label.className = "fb-item";
        const cb = document.createElement("input");
        cb.type = "checkbox";
        cb.addEventListener("change", () => {
          if (cb.checked) visibleCols.add(c.key); else visibleCols.delete(c.key);
          changed();
        });
        const name = document.createElement("span");
        name.className = "fb-item-name";
        name.textContent = c.label;
        label.append(cb, name);
        if (c.hint) {
          const hint = document.createElement("span");
          hint.className = "tb-cols-hint";
          hint.textContent = c.hint;
          label.appendChild(hint);
        }
        boxes.set(c.key, cb);
        list.appendChild(label);
      }

      function sync() {
        for (const [key, cb] of boxes) {
          cb.checked = visibleCols.has(key);
          cb.disabled = cb.checked && visibleCols.size === 1;
          cb.title = cb.disabled ? "At least one column stays visible" : "";
        }
      }
      function changed() {
        saveCols();
        applyColsToTable();
        sync();
      }

      if (reset) {
        reset.addEventListener("click", () => {
          visibleCols = allCols();
          changed();
        });
      }
      sync();
    }

    // ----------------------------
    // Header wiring (buttons + modals)
    // ----------------------------
    function wireHeader() {
      wireProgressTransfer();

      wireTableExport();

      const themeBtn = document.getElementById("theme-toggle");
      if (themeBtn) {
        themeBtn.addEventListener("click", () => {
          const current = document.documentElement.getAttribute("data-theme") || "dark";
          applyTheme(current === "dark" ? "light" : "dark");
        });
      }

      // Reset progress (localStorage + current session)
      const resetProgressBtn = document.getElementById("reset-progress");
      if (resetProgressBtn) {
        resetProgressBtn.addEventListener("click", () => {
          if (!confirm("Reset stored progress (\u2605 flagged / \u2713 reviewed) for this report?")) return;
          resetProgressForThisReport();
        });
      }

      // Toggle Readability
      const readableBtn = document.getElementById("toggle-readable");
      if (readableBtn) {
        readableBtn.addEventListener("click", () => {
          applyReadableMode(!readableMode);
          // recompute on render: just re-render the current page
          renderPage();
          updatePager();
        });
      }


      // Input Info modal
      // Review progress counters toggle the matching status filter (checkboxes in the Status card)
      const toggleStatusFilter = id => { const cb = document.getElementById(id); if (cb) cb.click(); };
      const reviewedBtn = document.getElementById("hdr-reviewed");
      if (reviewedBtn) reviewedBtn.addEventListener("click", () => toggleStatusFilter("filter-hide-done"));
      const flaggedBtn = document.getElementById("hdr-flagged");
      if (flaggedBtn) flaggedBtn.addEventListener("click", () => toggleStatusFilter("filter-flagged-only"));

      const infoBtn = document.getElementById("show-input-info");
      const modal = document.getElementById("input-info-modal");
      const closeBtn = document.getElementById("modal-close");

      if (infoBtn && modal && closeBtn) {
        function openModal() {
          const admin = document.getElementById("ji-admin"); // from the share list and the findings
          if (admin) admin.textContent = describeAdminAccess();
          const roles = document.getElementById("ji-roles");
          if (roles) roles.textContent = describeRoles();
          modal.classList.add("open");
          modal.setAttribute("aria-hidden", "false");
        }

        function closeModal() {
          modal.classList.remove("open");
          modal.setAttribute("aria-hidden", "true");
        }

        infoBtn.addEventListener("click", openModal);
        closeBtn.addEventListener("click", closeModal);

        // Job Info: numbers in the browser's format (like the header), SHA256 copy button
        modal.querySelectorAll("[data-num]").forEach(n => { n.textContent = Number(n.dataset.num).toLocaleString(); });
        const copySha = document.getElementById("ji-copy-sha");
        if (copySha) {
          copySha.addEventListener("click", () => {
            copyToClipboard(document.getElementById("ji-sha256").textContent.trim());
            copySha.textContent = "Copied";
            setTimeout(() => { copySha.textContent = "Copy"; }, 1200);
          });
        }

        modal.addEventListener("click", (e) => {
          if (e.target === modal) closeModal();
        });

        document.addEventListener("keydown", (e) => {
          if (e.key === "Escape") closeModal();
        });
      }
    }

    // ----------------------------
    // Filter UI (built from data)
    // One bar: search, severity and status toggles, Modified / Extension / Share dropdowns and
    // Reset. Below it: the visible row count and a removable tag per active filter.
    // Ctrl/Alt+click on a severity, year, extension or share shows only that entry.
    // ----------------------------

    // The filter controls (state + elements, no layout). Ids other code relies on:
    // q, clearSearch, resetFilters, facet-count-status, row-count, filter-flagged-only, filter-hide-done.
    function createFilterControls() {
      const SEVS = DEFAULT_SEVERITIES;
      const el = (tag, cls, text) => {
        const e = document.createElement(tag);
        if (cls) e.className = cls;
        if (text !== undefined) e.textContent = text;
        return e;
      };
      const button = (text, cls, title) => {
        const b = el("button", "fb-btn" + (cls ? " " + cls : ""), text);
        b.type = "button";
        if (title) b.title = title;
        return b;
      };
      const checkbox = checked => {
        const cb = el("input");
        cb.type = "checkbox";
        cb.checked = checked;
        return cb;
      };
      const isOnlyClick = e => e.ctrlKey || e.metaKey || e.altKey;

      const c = { el, button, onChange: [] };
      const changed = () => c.onChange.forEach(fn => fn());
      const refresh = () => { page = 1; applyAll(); changed(); };
      c.refresh = refresh;
      c.changed = changed;

      // ---- Search ----
      const search = el("input", "fb-search");
      search.id = "q";
      search.type = "text";
      search.autocomplete = "off";
      search.spellcheck = false;
      search.placeholder = "Search unc, rule, keyword, content\u2026";
      const cancelPendingSearch = () => {
        clearTimeout(searchTimer);
        searchTimer = null;
      };
      search.addEventListener("input", () => {
        searchQ = search.value.trim().toLowerCase();
        page = 1;
        cancelPendingSearch();
        invalidateFacetCounts();
        searchTimer = setTimeout(() => { searchTimer = null; applyAll(); changed(); }, 350);
      });
      const clearSearch = button("\u2715", "fb-clear", "Clear search");
      clearSearch.id = "clearSearch";
      clearSearch.addEventListener("click", () => { cancelPendingSearch(); search.value = ""; searchQ = ""; refresh(); search.focus(); });
      c.search = el("div", "fb-searchwrap");
      c.search.append(search, clearSearch);

      c.reset = button("Reset filters", "fb-reset", "Show all findings again");
      c.reset.id = "resetFilters";

      c.facetStatus = el("span", "facet-status fb-facet-status");
      c.facetStatus.id = "facet-count-status";
      c.facetStatus.setAttribute("role", "status");
      c.facetStatus.setAttribute("aria-live", "polite");

      c.rowCount = el("div", "fb-rowcount");
      c.rowCount.id = "row-count";

      // A toggle segment: a label around a visually hidden checkbox (keyboard and .click() still work)
      function segment(text, cls, checked, onToggle, onOnly) {
        const label = el("label", "fb-seg-item " + cls);
        const cb = checkbox(checked);
        cb.addEventListener("change", () => onToggle(cb.checked));
        if (onOnly) label.addEventListener("click", e => { if (isOnlyClick(e)) { e.preventDefault(); onOnly(); } });
        label.append(cb, el("span", "", text));
        return { label, cb };
      }

      // A list entry: visible checkbox, name, count on the right
      function listItem(text, cls, checked, onToggle, onOnly) {
        const label = el("label", "fb-item" + (cls ? " " + cls : ""));
        const cb = checkbox(checked);
        cb.addEventListener("change", () => onToggle(cb.checked));
        label.addEventListener("click", e => { if (isOnlyClick(e)) { e.preventDefault(); onOnly(); } });
        const name = el("span", "fb-item-name", text);
        name.title = text;
        label.append(cb, name);
        return { label, cb };
      }

      // ---- Severity ----
      c.severity = el("div", "fb-seg");
      const sevCbs = SEVS.map(sev => {
        const s = segment(sev, "fb-sev-" + sev.toLowerCase(), selectedSeverities.has(sev), on => {
          if (on) selectedSeverities.add(sev); else selectedSeverities.delete(sev);
          refresh();
        }, () => c.setSeverities([sev]));
        s.label.title = `Show or hide ${sev} findings (Ctrl+click: only ${sev})`;
        addFacetCount(s.label, "severity", SEVS.indexOf(sev));
        c.severity.appendChild(s.label);
        return s.cb;
      });
      c.setSeverities = list => {
        selectedSeverities = new Set(list);
        SEVS.forEach((s, i) => { sevCbs[i].checked = selectedSeverities.has(s); });
        refresh();
      };

      // ---- Status ----
      c.status = el("div", "fb-seg");
      const flagged = segment("\u2605 Flagged only", "fb-status", filterCheckOnly, on => { filterCheckOnly = on; refresh(); });
      flagged.cb.id = "filter-flagged-only";
      flagged.label.title = "Show only rows you flagged (\u2605)";
      addFacetCount(flagged.label, "status", 0);
      const hideDone = segment("\u2713 Hide reviewed", "fb-status", filterHideDone, on => { filterHideDone = on; refresh(); });
      hideDone.cb.id = "filter-hide-done";
      hideDone.label.title = "Hide rows you marked as reviewed (\u2713)";
      addFacetCount(hideDone.label, "status", 1);
      c.status.append(flagged.label, hideDone.label);

      // ---- Modified (years, newest first) ----
      const years = Array.from(new Set(rowYear)).sort((a, b) => b.localeCompare(a));
      selectedYears = new Set(years);
      c.years = years;
      c.yearList = el("div", "fb-list");
      const yearCbs = new Map();
      c.setYears = list => {
        selectedYears = new Set(list);
        for (const [y, cb] of yearCbs) cb.checked = selectedYears.has(y);
        refresh();
      };
      for (const y of years) {
        const item = listItem(y, "", true, on => {
          if (on) selectedYears.add(y); else selectedYears.delete(y);
          refresh();
        }, () => c.setYears([y]));
        addFacetCount(item.label, "year", facetYearIds.get(y));
        yearCbs.set(y, item.cb);
        c.yearList.appendChild(item.label);
      }
      c.yearAll = button("All", "fb-link");
      c.yearAll.addEventListener("click", () => c.setYears(years));
      c.yearNone = button("None", "fb-link");
      c.yearNone.addEventListener("click", () => c.setYears([]));

      // ---- Extension (All/None apply to the listed extensions) ----
      const exts = Array.from(new Set(rowExtKey)).sort((a, b) => a.localeCompare(b));
      selectedExtensions = new Set(exts);
      const extFilter = el("input", "fb-list-search");
      extFilter.id = "ext-filter";
      extFilter.type = "text";
      extFilter.placeholder = "Filter extensions\u2026 (e.g. .ps1)";
      const extList = el("div", "fb-list");
      let listedExts = exts;
      function renderExtList() {
        const ft = extFilter.value.trim().toLowerCase();
        listedExts = ft ? exts.filter(x => x.includes(ft)) : exts;
        facetTargets.extension.clear();
        extList.innerHTML = "";
        for (const ext of listedExts) {
          const item = listItem(ext, "", selectedExtensions.has(ext), on => {
            if (on) selectedExtensions.add(ext); else selectedExtensions.delete(ext);
            refresh();
          }, () => { selectedExtensions = new Set([ext]); renderExtList(); refresh(); });
          addFacetCount(item.label, "extension", facetExtensionIds.get(ext));
          extList.appendChild(item.label);
        }
      }
      function setListedExts(on) {
        for (const x of listedExts) { if (on) selectedExtensions.add(x); else selectedExtensions.delete(x); }
        renderExtList();
        refresh();
      }
      renderExtList();
      extFilter.addEventListener("input", renderExtList);
      const extAll = button("All", "fb-link", "Select every extension in the list");
      extAll.addEventListener("click", () => setListedExts(true));
      const extNone = button("None", "fb-link", "Clear every extension in the list");
      extNone.addEventListener("click", () => setListedExts(false));
      c.ext = { filter: extFilter, list: extList, all: extAll, none: extNone };

      // ---- Share: \\host\share with finding counts, noisiest first. All/None apply to the
      // shares currently listed, so "type a host name, then None" hides a whole host.
      // (plain string compare for ties: localeCompare is slow with tens of thousands of shares)
      const shareOrder = shares.map((_, id) => id)
        .sort((a, b) => (shares[b].count - shares[a].count) ||
                        (shares[a].key < shares[b].key ? -1 : shares[a].key > shares[b].key ? 1 : 0));
      const SHARE_LIST_MAX = 500; // render limit; All/None still cover every listed share
      let listedShares = shareOrder;
      const shareFilter = el("input", "fb-list-search");
      shareFilter.id = "share-filter";
      shareFilter.type = "text";
      shareFilter.placeholder = "Filter shares\u2026 (e.g. a host name)";
      const shareList = el("div", "fb-list fb-share-list");
      function renderShareList() {
        const ft = shareFilter.value.trim().toLowerCase();
        listedShares = ft ? shareOrder.filter(id => shares[id].key.includes(ft)) : shareOrder;
        facetTargets.share.clear();
        shareList.innerHTML = "";
        for (const id of listedShares.slice(0, SHARE_LIST_MAX)) {
          const item = listItem(shares[id].label, "fb-share", shareEnabled[id] === 1, on => {
            shareEnabled[id] = on ? 1 : 0;
            refresh();
          }, () => { shareEnabled.fill(0); shareEnabled[id] = 1; renderShareList(); refresh(); });
          addFacetCount(item.label, "share", id);
          shareList.appendChild(item.label);
        }
        if (listedShares.length > SHARE_LIST_MAX) {
          shareList.appendChild(el("div", "fb-hint",
            `\u2026 and ${listedShares.length - SHARE_LIST_MAX} more (type to narrow the list; All/None include them)`));
        }
      }
      function setListedShares(on) {
        for (const id of listedShares) shareEnabled[id] = on ? 1 : 0;
        renderShareList();
        refresh();
      }
      renderShareList();
      shareFilter.addEventListener("input", renderShareList);
      const shareAll = button("All", "fb-link", "Show every share in the list");
      shareAll.addEventListener("click", () => setListedShares(true));
      const shareNone = button("None", "fb-link", "Hide every share in the list");
      shareNone.addEventListener("click", () => setListedShares(false));
      c.share = { filter: shareFilter, list: shareList, all: shareAll, none: shareNone };

      // ---- Current filter summary (badges and tags) ----
      c.summary = () => {
        let sharesShown = 0;
        for (let id = 0; id < shares.length; id++) sharesShown += shareEnabled[id];
        return {
          search: searchQ,
          severity: { on: selectedSeverities.size, total: SEVS.length, names: SEVS.filter(s => selectedSeverities.has(s)) },
          year: { on: selectedYears.size, total: years.length, names: years.filter(y => selectedYears.has(y)) },
          extension: { on: selectedExtensions.size, total: exts.length },
          share: { on: sharesShown, total: shares.length },
          flagged: filterCheckOnly,
          hideDone: filterHideDone
        };
      };

      // Reset one filter group (call c.refresh() afterwards)
      c.resetGroup = name => {
        if (name === "search") { cancelPendingSearch(); search.value = ""; searchQ = ""; }
        if (name === "severity") { selectedSeverities = new Set(SEVS); sevCbs.forEach(cb => { cb.checked = true; }); }
        if (name === "year") { selectedYears = new Set(years); for (const cb of yearCbs.values()) cb.checked = true; }
        if (name === "extension") { selectedExtensions = new Set(exts); extFilter.value = ""; renderExtList(); }
        if (name === "share") { shareEnabled.fill(1); shareFilter.value = ""; renderShareList(); }
        if (name === "flagged") { filterCheckOnly = false; flagged.cb.checked = false; }
        if (name === "hideDone") { filterHideDone = false; hideDone.cb.checked = false; }
      };
      c.reset.addEventListener("click", () => {
        ["search", "severity", "year", "extension", "share", "flagged", "hideDone"].forEach(c.resetGroup);
        refresh();
      });

      // Used by the Hosts overview: show only these shares (ids into shares[])
      c.showOnlyShares = ids => {
        shareEnabled.fill(0);
        for (const id of ids) shareEnabled[id] = 1;
        shareFilter.value = "";
        renderShareList();
        refresh();
      };
      // Used by the Hosts overview (Hide / Unhide): show or hide these shares, keep the others
      c.setSharesShown = (ids, on) => {
        for (const id of ids) shareEnabled[id] = on ? 1 : 0;
        renderShareList();
        refresh();
      };

      return c;
    }

    function buildFilterMenu() {
      const filterMenu = document.getElementById("filter-menu");
      filterMenu.innerHTML = "";
      const c = createFilterControls();
      filterControls = c;
      const el = c.el;

      // Dropdowns (one open at a time; click outside or Escape closes)
      let openDd = null;
      function closeDropdown() {
        if (!openDd) return;
        openDd.panel.hidden = true;
        openDd.btn.setAttribute("aria-expanded", "false");
        openDd = null;
      }
      function dropdown(title, panelCls) {
        const wrap = el("div", "fb-dd");
        const btn = c.button("", "fb-dd-btn");
        btn.setAttribute("aria-haspopup", "true");
        btn.setAttribute("aria-expanded", "false");
        const badge = el("span", "fb-badge");
        btn.append(el("span", "", title), badge, el("span", "fb-caret", "\u25BE"));
        const panel = el("div", "fb-panel " + panelCls);
        panel.hidden = true;
        const dd = { wrap, btn, badge, panel };
        btn.addEventListener("click", () => {
          if (openDd === dd) { closeDropdown(); return; }
          closeDropdown();
          panel.hidden = false;
          // Buttons in the right half open right-aligned, so the panel stays inside the window
          // even when the bar reflows (e.g. once the filter counts arrive)
          const b = btn.getBoundingClientRect();
          panel.classList.toggle("fb-right", b.left + b.width / 2 > window.innerWidth / 2);
          // Narrow windows: nudge the panel back inside the screen
          panel.style.transform = "";
          const r = panel.getBoundingClientRect();
          let dx = 0;
          if (r.right > window.innerWidth - 8) dx = window.innerWidth - 8 - r.right;
          if (r.left + dx < 8) dx = 8 - r.left;
          if (dx) panel.style.transform = `translateX(${dx}px)`;
          btn.setAttribute("aria-expanded", "true");
          openDd = dd;
          const input = panel.querySelector("input[type=text]");
          if (input) input.focus();
        });
        wrap.append(btn, panel);
        return dd;
      }
      document.addEventListener("mousedown", e => { if (openDd && !openDd.wrap.contains(e.target)) closeDropdown(); });
      document.addEventListener("keydown", e => { if (e.key === "Escape") closeDropdown(); });

      function panelHead(title, ...actions) {
        const h = el("div", "fb-panel-head");
        h.append(el("span", "fb-panel-title", title), el("span", "fb-grow"), ...actions);
        return h;
      }
      function scroll(list) {
        const s = el("div", "fb-scroll");
        s.appendChild(list);
        return s;
      }

      // Modified: year list + "modified since" shortcuts
      const ddYear = dropdown("Modified", "fb-panel-year");
      const quick = el("div", "fb-quick");
      const newest = parseInt(c.years.find(y => /^\d{4}$/.test(y)) || "", 10);
      if (!isNaN(newest)) {
        quick.appendChild(el("span", "fb-hint", "Modified since:"));
        for (const n of [1, 2, 3, 5]) {
          const since = newest - n + 1;
          const b = c.button(String(since), "fb-link", `Only files modified ${since} or later`);
          b.addEventListener("click", () => c.setYears(c.years.filter(y => /^\d{4}$/.test(y) && +y >= since)));
          quick.appendChild(b);
        }
      }
      ddYear.panel.append(panelHead("Modified (year)", c.yearAll, c.yearNone), scroll(c.yearList), quick,
                          el("div", "fb-hint fb-tip", "Ctrl+click a year: only that year"));

      // Extension and Share: filter box + list
      function listPanel(dd, title, parts) {
        dd.panel.append(panelHead(title, parts.all, parts.none), parts.filter, scroll(parts.list),
                        el("div", "fb-hint fb-tip", "Ctrl+click: only this one \u00B7 All/None apply to the listed entries"));
      }
      const ddExt = dropdown("Extension", "fb-panel-ext");
      listPanel(ddExt, "Extension", c.ext);
      const ddShare = dropdown("Share", "fb-panel-share");
      listPanel(ddShare, "Share", c.share);

      const bar = el("div", "fb-bar");
      bar.append(c.search, c.severity, c.status, ddYear.wrap, ddExt.wrap, ddShare.wrap,
                 el("span", "fb-grow"), c.reset);

      // The count status ("Updating counts...") sits on the second line so the bar never reflows
      const active = el("div", "fb-active");
      const tags = el("div", "fb-tags");
      active.append(c.rowCount, tags, c.facetStatus);
      filterMenu.append(bar, active);

      function setBadge(dd, g) {
        dd.badge.textContent = g.on === g.total ? "all" : `${g.on}/${g.total}`;
        dd.btn.classList.toggle("fb-filtered", g.on !== g.total);
      }
      function tag(text, group) {
        const t = c.button("", "fb-tag", "Remove this filter");
        t.append(el("span", "", text), el("span", "fb-x", "\u2715"));
        t.addEventListener("click", () => { c.resetGroup(group); c.refresh(); });
        tags.appendChild(t);
      }
      c.onChange.push(() => {
        const s = c.summary();
        setBadge(ddYear, s.year);
        setBadge(ddExt, s.extension);
        setBadge(ddShare, s.share);
        tags.innerHTML = "";
        if (s.search) tag(`Search: "${s.search}"`, "search");
        if (s.severity.on < s.severity.total) tag(`Severity: ${s.severity.names.join(", ") || "none"}`, "severity");
        if (s.year.on < s.year.total) {
          tag(s.year.on <= 3 ? `Modified: ${s.year.names.join(", ") || "none"}` : `Modified: ${s.year.on} of ${s.year.total} years`, "year");
        }
        if (s.extension.on < s.extension.total) tag(`Extension: ${s.extension.on} of ${s.extension.total}`, "extension");
        if (s.share.on < s.share.total) tag(`Share: ${s.share.on} of ${s.share.total}`, "share");
        if (s.flagged) tag("\u2605 Flagged only", "flagged");
        if (s.hideDone) tag("\u2713 Reviewed hidden", "hideDone");
      });
      c.changed();
    }

    // ----------------------------
    // Bulk actions: apply to every row matching the current filters (all pages)
    // ----------------------------
    const BULK_CONFIRM_ABOVE = 50; // ask before changing more rows than this
    let lastBulk = null;           // { label, before: [rowIndex, check, done][] } for Undo

    function updateBulkBar() {
      const n = view.length;
      const countEl = document.getElementById("bulk-count");
      if (countEl) countEl.textContent = `Applies to all ${n.toLocaleString()} rows matching the filters, on all pages.`;
      const menuLabel = document.getElementById("bulk-menu-label");
      if (menuLabel) menuLabel.textContent = `Mark ${n.toLocaleString()} rows`;

      for (const id of ["bulk-flag", "bulk-done", "bulk-clear"]) {
        const b = document.getElementById(id);
        if (b) b.disabled = (n === 0);
      }

      const undo = document.getElementById("bulk-undo");
      if (undo) {
        undo.disabled = !lastBulk;
        undo.textContent = lastBulk ? `Undo "${lastBulk.label}" (${lastBulk.before.length.toLocaleString()})` : "Undo";
      }
    }

    function bulkApply(label, change) {
      const rows = view.slice();
      if (!rows.length) return;
      if (rows.length > BULK_CONFIRM_ABOVE &&
          !confirm(`${label}: ${rows.length.toLocaleString()} rows (every row matching the current filters, on all pages)?`)) return;

      lastBulk = { label, before: rows.map(i => [i, !!data[i].check, !!data[i].done]) };
      for (const i of rows) change(data[i]);
      queueSaveMarks(rows);
      applyAll();
    }

    function bulkUndo() {
      if (!lastBulk) return;
      const rows = [];
      for (const [i, c, d] of lastBulk.before) {
        data[i].check = c;
        data[i].done = d;
        rows.push(i);
      }
      lastBulk = null;
      queueSaveMarks(rows);
      applyAll();
    }

    // A later single change would be overwritten by Undo, so Undo only covers the last action
    function forgetBulkUndo() {
      if (!lastBulk) return;
      lastBulk = null;
      updateBulkBar();
    }

    function wireBulkBar() {
      const on = (id, fn) => { const b = document.getElementById(id); if (b) b.addEventListener("click", fn); };
      on("bulk-flag", () => bulkApply("Flag all", r => { r.check = true; }));
      on("bulk-done", () => bulkApply("Mark all done", r => { r.done = true; }));
      on("bulk-clear", () => bulkApply("Clear marks", r => { r.check = false; r.done = false; }));
      on("bulk-undo", bulkUndo);
    }

    // ----------------------------
    // Table toolbar: the Mark rows menu, and pinning below the report header
    // ----------------------------
    function wireToolbar() {
      const menus = Array.from(document.querySelectorAll(".tb-menu"));
      const closeMenus = () => menus.forEach(m => {
        m.querySelector(".tb-menu-panel").hidden = true;
        m.querySelector(".tb-menu-btn").setAttribute("aria-expanded", "false");
      });
      for (const menu of menus) {
        const btn = menu.querySelector(".tb-menu-btn");
        const panel = menu.querySelector(".tb-menu-panel");
        btn.addEventListener("click", () => {
          const open = panel.hidden;
          closeMenus();
          panel.hidden = !open;
          btn.setAttribute("aria-expanded", String(open));
        });
        // Disabled buttons never fire click, so any button click is a chosen item. (Undo disables
        // itself while handling its click, so checking :disabled here would keep the menu open.)
        // Buttons marked data-keep-open (Columns: Reset) and checkboxes leave the menu open.
        panel.addEventListener("click", e => { if (e.target.closest("button:not([data-keep-open])")) closeMenus(); });
      }
      document.addEventListener("mousedown", e => { if (!e.target.closest(".tb-menu")) closeMenus(); });
      document.addEventListener("keydown", e => { if (e.key === "Escape") closeMenus(); });

      // The toolbar sticks below the report header and the table header below the toolbar;
      // both offsets follow the real heights (the header wraps on narrow windows)
      const header = document.getElementById("report-header");
      const toolbar = document.getElementById("pager");
      if (!toolbar) return;
      const setOffsets = () => {
        const style = document.documentElement.style;
        style.setProperty("--tb-top", (header ? header.getBoundingClientRect().height : 0) + "px");
        style.setProperty("--tb-h", toolbar.getBoundingClientRect().height + "px");
      };
      setOffsets();
      if (window.ResizeObserver) {
        const observer = new ResizeObserver(setOffsets);
        observer.observe(toolbar);
        if (header) observer.observe(header);
      } else {
        window.addEventListener("resize", setOffsets);
      }
    }

    // ----------------------------
    // Hosts overview (Hosts button): one row per host with its shares, findings per severity,
    // and review progress; a host expands to its shares. Counts cover the whole
    // report, or only the rows matching the filters ("Match current filters"). "Show only" and
    // "Hide" / "Unhide" set the table's Share filter for a host or a share.
    // ----------------------------
    const shareList = (() => {
      try { return JSON.parse(document.getElementById("share-data").textContent) || []; } catch { return []; }
    })();
    const hostOfUnc = unc => { const m = /^\\\\([^\\]+)/.exec(unc || ""); return m ? m[1] : "(other paths)"; };

    // Hosts and their shares (from the share list and the findings) never change, so they are
    // built once, on the first open. Host and share keys are lower-case.
    let hostIndex = null;
    function buildHostIndex() {
      const hosts = new Map(), shareByKey = new Map();
      const getShare = (key, label) => {
        let s = shareByKey.get(key);
        if (!s) {
          const hostLabel = hostOfUnc(label), hostKey = hostLabel.toLowerCase();
          let h = hosts.get(hostKey);
          if (!h) { h = { key: hostKey, label: hostLabel, shares: [] }; hosts.set(hostKey, h); }
          s = { key, label, comment: "", listed: false, id: -1 };
          shareByKey.set(key, s);
          h.shares.push(s);
        }
        return s;
      };
      // Readable shares from the [Share] lines (with their comment, if the log has one)
      for (const s of shareList) {
        const unc = String(s.unc || "");
        if (!unc) continue;
        const sh = getShare(unc.toLowerCase(), unc);
        sh.listed = true;
        sh.comment = s.comment || "";
      }
      // Shares of the findings (ids are what the Share filter uses)
      shares.forEach((s, id) => { getShare(s.key, s.label).id = id; });
      const list = Array.from(hosts.values());
      for (const h of list) {
        h.shareCount = h.shares.length;
        h.shareIds = h.shares.filter(s => s.id >= 0).map(s => s.id);
        h.search = h.key + "\n" + h.shares.map(s => s.key).join("\n"); // what the search box matches
        // Admin access: a readable C$ or ADMIN$ (listed in the [Share] lines or holding findings)
        // normally needs local admin rights. Other drive shares (D$, ...) are often shared by hand.
        // A domain controller has both SYSVOL and NETLOGON.
        const names = new Set();
        for (const s of h.shares) {
          const name = shareNameOfUnc(s.key);
          names.add(name);
          s.admin = name === "c$" || name === "admin$";
        }
        h.adminShares = h.shares.filter(s => s.admin).map(s => shareNameOfUnc(s.label)).sort();
        h.admin = h.adminShares.length > 0;
        h.dc = names.has("sysvol") && names.has("netlogon");
        // Server roles from well-known share names: [{ role, hint, shares: ["WsusContent", ...] }]
        h.roleTags = [];
        for (const r of HOST_ROLES) {
          const found = h.shares.filter(s => r.test(shareNameOfUnc(s.key))).map(s => shareNameOfUnc(s.label));
          if (found.length) h.roleTags.push({ role: r.role, hint: r.hint, shares: found.sort() });
        }
        h.roles = (h.dc ? ["DC"] : []).concat(h.roleTags.map(t => t.role)); // export, search, Job Info
        h.hostSearch = h.key + (h.roles.length ? "\n" + h.roles.join("\n").toLowerCase() : "");
        h.search += h.roles.length ? "\n" + h.roles.join("\n").toLowerCase() : ""; // "wsus", "sccm", "ca?"
      }
      return list;
    }
    // Server roles, recognized by share names (lower-case). Only readable shares are in the share
    // list, so a missing tag does not mean the role is missing. DC: SYSVOL + NETLOGON (see above).
    const HOST_ROLES = [
      { role: "SCCM site", hint: "Configuration Manager site server",
        test: n => n === "sms_site" || /^sms_[a-z0-9]{3}$/.test(n) },
      { role: "SCCM DP", hint: "Configuration Manager distribution point (content library, packages, PXE)",
        test: n => /^sccmcontentlib[a-z]?\$$/.test(n) || /^smspkg[a-z]\$$/.test(n) || n === "smssig$" || n === "sms_dp$" },
      { role: "WSUS", hint: "Windows Server Update Services",
        test: n => n === "wsuscontent" || n === "updateservicespackages" || n === "wsustemp" },
      { role: "CA?", hint: "Possible certificate authority (the CertEnroll publication point can be on another server)",
        test: n => n === "certenroll" || n === "certenroll$" },
      { role: "WDS", hint: "Windows Deployment Services (boot images)",
        test: n => n === "reminst" },
      { role: "MDT", hint: "MDT deployment share (check Bootstrap.ini / CustomSettings.ini)",
        test: n => n === "deploymentshare$" || n === "mdtdeploymentshare$" },
      { role: "Abacus", hint: "Abacus business software (ERP: accounting, payroll, HR data)",
        test: n => n === "abac" || n === "abac$" }
    ];
    function getHostIndex() {
      if (!hostIndex) hostIndex = buildHostIndex();
      return hostIndex;
    }
    // "\\host\share" -> "share"
    function shareNameOfUnc(unc) { return String(unc).split("\\").slice(3).join("\\"); }

    // Job Info: server roles, e.g. "2 DC, 1 SCCM site, 1 WSUS"
    function describeRoles() {
      const count = new Map();
      for (const h of getHostIndex()) for (const r of h.roles) count.set(r, (count.get(r) || 0) + 1);
      const order = ["DC", ...HOST_ROLES.map(r => r.role)];
      const parts = order.filter(r => count.has(r)).map(r => `${count.get(r).toLocaleString()} ${r}`);
      return parts.length ? parts.join(", ") : "none recognized";
    }

    // Job Info: hosts with admin access, e.g. "52 hosts (1 DC)"
    function describeAdminAccess() {
      const admin = getHostIndex().filter(h => h.admin), dcs = admin.filter(h => h.dc).length;
      if (!admin.length) return "none";
      return `${admin.length.toLocaleString()} host${admin.length === 1 ? "" : "s"}` +
        (dcs ? ` (${dcs.toLocaleString()} DC${dcs === 1 ? "" : "s"})` : "");
    }

    // Counts per share in one pass over the findings (by share id), then summed up per host
    function computeHostStats(onlyMatching) {
      getHostIndex();
      const n = shares.length; // slot n stays 0: listed shares without findings (id -1)
      const count = new Uint32Array(n + 1), sev = new Uint32Array((n + 1) * 4), reviewed = new Uint32Array(n + 1),
            flagged = new Uint32Array(n + 1);
      const rows = onlyMatching ? view.length : rowCount;
      for (let k = 0; k < rows; k++) {
        const i = onlyMatching ? view[k] : k;
        const id = rowShareId[i], r = data[i];
        count[id]++;
        if (rowSevRank[i] < 4) sev[id * 4 + rowSevRank[i]]++;
        if (r.done) reviewed[id]++;
        if (r.check) flagged[id]++;
      }
      for (const h of hostIndex) {
        h.findings = 0; h.sev = [0, 0, 0, 0]; h.reviewed = 0; h.flagged = 0; h.sharesWithFindings = 0;
        for (const s of h.shares) {
          const j = s.id >= 0 ? s.id : n;
          s.findings = count[j];
          s.sev = [sev[j * 4], sev[j * 4 + 1], sev[j * 4 + 2], sev[j * 4 + 3]];
          s.reviewed = reviewed[j];
          s.flagged = flagged[j];
          h.findings += s.findings;
          for (let v = 0; v < 4; v++) h.sev[v] += s.sev[v];
          h.reviewed += s.reviewed;
          h.flagged += s.flagged;
          if (s.findings) h.sharesWithFindings++;
        }
      }
      return hostIndex;
    }

    // Name order on the lower-case keys (plain string compare: localeCompare is slow with
    // thousands of hosts, and most of them tie on 0 findings)
    const byKey = (a, b) => a.key < b.key ? -1 : a.key > b.key ? 1 : 0;
    // Default order: most Black, then most Red, then most findings
    const byRisk = (a, b) => (b.sev[0] - a.sev[0]) || (b.sev[1] - a.sev[1]) || (b.findings - a.findings) || byKey(a, b);

    // ---- Hosts overview export (Export menu: Copy / Download) ----
    // Content of the listed hosts (current sort order; shares in risk order), as a table:
    //   hosts        host names                    shares       UNC paths
    //   hostCounts   one row per host with counts  shareCounts  one row per share with its host
    // With a search that matches share names only, the share contents include just those shares.
    // onlyWithFindings ("Respect the table's filters", counts from the matching findings): leave
    // out hosts and shares without findings.
    // JSON uses `keys`; shareCounts also has `nested` (each host with its counts and its shares).
    function buildHostsExport(list, content, query = "", onlyWithFindings = false) {
      if (onlyWithFindings) list = list.filter(h => h.findings > 0);
      const COUNT_HEAD = ["Findings", "Black", "Red", "Yellow", "Green", "Reviewed", "Flagged"];
      const COUNT_KEYS = ["findings", "black", "red", "yellow", "green", "reviewed", "flagged"];
      const counts = o => [o.findings, ...o.sev, o.reviewed, o.flagged];
      // A search for the host name or a role (e.g. "wsus") keeps all of the host's shares
      const sharesOf = h => (!query || h.hostSearch.includes(query) ? h.shares : h.shares.filter(s => s.key.includes(query)))
        .filter(s => !onlyWithFindings || s.findings > 0);
      const shareName = s => String(s.label).split("\\").slice(3).join("\\") || s.label;
      // Admin / DC: true / false (JSON), yes / no (CSV, TSV, TXT). Roles: list (JSON), "DC; WSUS"
      const hostHead = ["Host", "Admin", "DC", "Roles", "Shares", "Shares with findings", ...COUNT_HEAD];
      const hostKeys = ["host", "admin", "dc", "roles", "shareCount", "sharesWithFindings", ...COUNT_KEYS];
      const hostRow = h => [h.label, !!h.admin, !!h.dc, h.roles, h.shareCount, h.sharesWithFindings, ...counts(h)];

      if (content === "hosts") return { head: ["Host"], keys: ["host"], rows: list.map(h => [h.label]), plain: true };
      if (content === "shares") {
        const rows = [];
        for (const h of list) for (const s of sharesOf(h)) rows.push([s.label]);
        return { head: ["UNC"], keys: ["unc"], rows, plain: true };
      }
      if (content === "hostCounts") return { head: hostHead, keys: hostKeys, rows: list.map(hostRow) };

      // One row per share; Admin / DC / Roles belong to the host (JSON: on the host, not on its shares)
      const head = ["Host", "Admin", "DC", "Roles", "Share", "UNC", "Comment", ...COUNT_HEAD];
      const keys = ["host", "admin", "dc", "roles", "share", "unc", "comment", ...COUNT_KEYS];
      const rows = [], nested = [];
      for (const h of list) {
        const shareRows = sharesOf(h).map(s => [h.label, !!h.admin, !!h.dc, h.roles, shareName(s), s.label, s.comment, ...counts(s)]);
        if (!shareRows.length) continue; // only with findings: the matching shares have none
        rows.push(...shareRows);
        nested.push({ ...hostsExportObject(hostKeys, hostRow(h)), shares: shareRows.map(r => hostsExportObject(keys.slice(4), r.slice(4))) });
      }
      return { head, keys, rows, nested };
    }
    // Row -> object for JSON
    function hostsExportObject(keys, row) {
      const o = {};
      keys.forEach((k, i) => { o[k] = row[i]; });
      return o;
    }

    const HOSTS_EXPORT_FORMATS = {
      csv:  { ext: "csv",  type: "text/csv;charset=utf-8" },
      tsv:  { ext: "tsv",  type: "text/tab-separated-values;charset=utf-8" },
      json: { ext: "json", type: "application/json;charset=utf-8" },
      txt:  { ext: "txt",  type: "text/plain;charset=utf-8" }
    };
    function formatHostsExport(x, format) {
      if (format === "json") {
        const value = x.plain ? x.rows.map(r => r[0]) : x.nested || x.rows.map(r => hostsExportObject(x.keys, r));
        return JSON.stringify(value, null, 2);
      }
      const str = v => typeof v === "boolean" ? (v ? "yes" : "no") : Array.isArray(v) ? v.join("; ") : String(v); // Admin / DC / Roles
      const oneLine = v => str(v).replace(/[\t\r\n]+/g, " ");
      if (format === "tsv") return [x.head, ...x.rows].map(r => r.map(oneLine).join("\t")).join("\n");
      if (format === "txt") {
        if (x.plain) return x.rows.map(r => oneLine(r[0])).join("\n");
        // Aligned columns (numbers right-aligned, with digit grouping) for notes and reports
        const numeric = x.head.map((_, c) => x.rows.length > 0 && typeof x.rows[0][c] === "number");
        const table = [x.head, ...x.rows.map(r => r.map(v => typeof v === "number" ? facetNumberFormat.format(v) : oneLine(v)))];
        const width = x.head.map((_, c) => Math.max(...table.map(r => r[c].length)));
        const line = r => r.map((v, c) => numeric[c] ? v.padStart(width[c]) : v.padEnd(width[c])).join("  ").trimEnd();
        return [line(table[0]), width.map(w => "-".repeat(w)).join("  "), ...table.slice(1).map(line)].join("\n");
      }
      const cell = v => /[",\r\n]/.test(str(v)) ? '"' + str(v).replace(/"/g, '""') + '"' : str(v);
      return [x.head, ...x.rows].map(r => r.map(cell).join(",")).join("\n");
    }

    function wireHostsOverview() {
      const modal = document.getElementById("hosts-modal");
      const openBtn = document.getElementById("show-hosts");
      if (!modal || !openBtn) return;
      const table = document.getElementById("hosts-table");
      const search = document.getElementById("hosts-search");
      const match = document.getElementById("hosts-match");
      const nf = n => facetNumberFormat.format(n); // ~30x faster than toLocaleString() per call (thousands per render)
      const SEV = ["black", "red", "yellow", "green"];
      const COLS = [["host", "Host"], ["shares", "Shares"], ["findings", "Findings"], ["black", "Black"], ["red", "Red"],
                    ["yellow", "Yellow"], ["green", "Green"], ["reviewed", "Reviewed"], ["flagged", "Flagged"], ["", "Actions"]];
      // Render limits (layout cost grows with the rows): at most 500 hosts, and no new host once
      // 1,000 rows (hosts + expanded shares) are rendered. Export still covers every listed host.
      const HOSTS_LIST_MAX = 500, ROWS_MAX = 1000;
      let sortKey = "risk", sortAsc = false;
      let stats = null;  // hosts with counts: recounted on open and when "Match current filters" changes
      let sorted = null; // stats in the current sort order: re-sorted when the counts or the sort change
      let listed = [];   // sorted hosts that match the search (what Export exports)
      let typingTimer = null; // search renders once typing pauses
      const expanded = new Set(); // keys of the hosts whose shares are shown
      // Expand all / Collapse all: applies to the listed hosts (the search narrows it); the label
      // says "Collapse all" once every rendered host is expanded
      const expandBtn = document.getElementById("hosts-expand");
      const allExpanded = hosts => hosts.length > 0 && hosts.every(h => expanded.has(h.key));
      expandBtn.addEventListener("click", () => {
        if (typingTimer) render(); // act on what the search box says
        const collapse = allExpanded(listed.slice(0, HOSTS_LIST_MAX));
        for (const h of listed) { if (collapse) expanded.delete(h.key); else expanded.add(h.key); }
        render();
      });

      // Sort value per column (Host sorts by the lower-case name)
      const SORT_VALUE = {
        host: h => h.key, shares: h => h.shareCount, findings: h => h.findings, black: h => h.sev[0], red: h => h.sev[1],
        yellow: h => h.sev[2], green: h => h.sev[3], reviewed: h => h.reviewed, flagged: h => h.flagged
      };
      function sortHosts(list) {
        if (sortKey === "risk") return list.sort(byRisk);
        const value = SORT_VALUE[sortKey], dir = sortAsc ? 1 : -1;
        return list.sort((a, b) => {
          const va = value(a), vb = value(b);
          return ((va < vb ? -1 : va > vb ? 1 : 0) * dir) || byKey(a, b);
        });
      }
      const sevCells = sev => sev.map((n, s) => `<td class="h-num ji-s-${SEV[s]}${n ? "" : " h-0"}">${nf(n)}</td>`).join("");
      const sharePart = label => { const p = String(label).split("\\"); return p.length > 3 ? p.slice(3).join("\\") : label; };
      const DOT = " " + String.fromCharCode(0xB7) + " ";
      // Actions are left-aligned: an invisible "Show only" keeps Hide in place where there is none
      const SHOW_ONLY_GHOST = '<button type="button" class="h-ghost" tabindex="-1" aria-hidden="true" disabled>Show only</button>';
      // Admin access (readable C$ / ADMIN$) and domain controllers (SYSVOL + NETLOGON)
      const adminOnly = document.getElementById("hosts-admin"); // "Admin hosts only"
      adminOnly.addEventListener("change", () => render());
      function hostBadge(h) {
        const via = escapeHtml(h.adminShares.join(", "));
        // Server roles (SCCM, WSUS, CA?, WDS, MDT): neutral tags after the ADMIN / DC badge
        const roles = h.roleTags.map(t => ` <span class="h-badge h-badge-role" title="${escapeHtml(`${t.hint}. Shares: ${t.shares.join(", ")}`)}">${escapeHtml(t.role)}</span>`).join("");
        if (h.admin && h.dc) return ` <span class="h-badge h-badge-dcadmin" title="Domain controller (SYSVOL and NETLOGON) with readable admin shares: ${via}. Admin access on a DC usually means domain admin.">ADMIN &middot; DC</span>` + roles;
        if (h.admin) return ` <span class="h-badge h-badge-admin" title="Readable admin shares: ${via}. The scanning account is probably local admin on this host.">ADMIN</span>` + roles;
        if (h.dc) return ` <span class="h-badge h-badge-dc" title="Domain controller (SYSVOL and NETLOGON); no readable C$ or ADMIN$">DC</span>` + roles;
        return roles;
      }

      // Count the findings again (marks and filters may have changed while the window was closed).
      // keepOrder: keep the rows where they are (after Hide / Unhide, so the row does not jump away).
      function recount(keepOrder = false) {
        stats = computeHostStats(match.checked);
        if (!keepOrder) sorted = null;
        let findings = 0, shareTotal = 0;
        for (const h of stats) { findings += h.findings; shareTotal += h.shareCount; }
        document.getElementById("hosts-summary").textContent =
          `${nf(stats.length)} hosts \u00B7 ${nf(shareTotal)} shares \u00B7 ${nf(findings)} findings${match.checked ? " matching the filters" : ""}`;
        // "... admin on 52 hosts (1 DC)"; the Admin hosts only filter is off when there is none
        const adminHosts = stats.filter(h => h.admin).length, adminDcs = stats.filter(h => h.admin && h.dc).length;
        if (adminHosts) {
          document.getElementById("hosts-summary").textContent += `${DOT}admin on ${nf(adminHosts)} host${adminHosts === 1 ? "" : "s"}` +
            (adminDcs ? ` (${nf(adminDcs)} DC${adminDcs === 1 ? "" : "s"})` : "");
        }
        adminOnly.disabled = !adminHosts;
        if (!adminHosts) adminOnly.checked = false;
        adminOnly.parentElement.title = adminHosts
          ? "Show only hosts where the scanning account can read C$ or ADMIN$ (usually local admin)"
          : "No host with a readable C$ or ADMIN$ in this report";
        render();
      }

      // Search, sort and expand only re-filter the counted hosts (and re-sort after a sort change)
      function render() {
        clearTimeout(typingTimer);
        typingTimer = null;
        if (!sorted) {
          sorted = sortHosts(stats.slice());
          for (const h of sorted) h.shares.sort(byRisk); // expanded rows and the shares CSV
        }
        const q = search.value.trim().toLowerCase(), onlyAdmin = adminOnly.checked;
        listed = q || onlyAdmin ? sorted.filter(h => (!onlyAdmin || h.admin) && (!q || h.search.includes(q))) : sorted;

        const arrow = key => key === sortKey ? (sortAsc ? "\u25B2" : "\u25BC") : (sortKey === "risk" && (key === "black" || key === "red") ? "\u25BC" : "");
        table.tHead.innerHTML = "<tr>" + COLS.map(([key, label]) => key
          ? `<th data-key="${key}" class="${key === "host" ? "" : "h-num"}">${label}<span class="h-arrow">${arrow(key)}</span></th>`
          : `<th class="h-act-head">${label}</th>`).join("") + "</tr>"; // Actions: not sortable

        const rows = [];
        const shown = listed.slice(0, HOSTS_LIST_MAX);
        expandBtn.textContent = allExpanded(shown) ? "Collapse all" : "Expand all";
        expandBtn.disabled = shown.length === 0;
        let rendered = 0; // hosts rendered (a host always comes with all of its expanded shares)
        for (const h of shown) {
          if (rows.length >= ROWS_MAX) break;
          rendered++;
          const open = expanded.has(h.key);
          // Hidden = the Share filter hides it (only shares with findings have a filter entry)
          let hiddenShares = 0;
          for (const id of h.shareIds) if (!shareEnabled[id]) hiddenShares++;
          const hidden = hiddenShares > 0 && hiddenShares === h.shareIds.length;
          const tag = hidden ? ` <span class="h-tag" title="Hidden in the table (Share filter)">hidden</span>`
            : hiddenShares ? ` <span class="h-tag" title="${hiddenShares} of ${h.shareIds.length} shares with findings are hidden in the table (Share filter)">partly hidden</span>` : "";
          const hostAttr = `data-host="${escapeHtml(h.key)}"`;
          rows.push(`<tr class="h-row${h.findings ? "" : " h-zero"}${hidden ? " h-hidden" : ""}">
            <td class="h-name"><button type="button" class="h-caret" data-toggle="${escapeHtml(h.key)}" aria-expanded="${open}" title="${open ? "Hide" : "Show"} shares">${open ? "\u25BE" : "\u25B8"}</button><span data-toggle="${escapeHtml(h.key)}">${escapeHtml(h.label)}</span>${hostBadge(h)}${tag}</td>
            <td class="h-num">${nf(h.shareCount)} <span class="h-dim">\u00B7 ${nf(h.sharesWithFindings)} with findings</span></td>
            <td class="h-num"><b>${nf(h.findings)}</b></td>${sevCells(h.sev)}
            <td class="h-num">${nf(h.reviewed)}</td><td class="h-num">${nf(h.flagged)}</td>
            <td class="h-act">${h.findings ? `<button type="button" class="h-only" ${hostAttr} title="Show only this host's shares in the table">Show only</button>` : h.shareIds.length ? SHOW_ONLY_GHOST : ""}${h.shareIds.length
              ? `<button type="button" class="h-hide" ${hostAttr}${hidden ? ` data-unhide="1" title="Show this host's findings in the table again">Unhide` : ` title="Hide this host's findings in the table">Hide`}</button>` : ""}</td>
          </tr>`);
          if (!open) continue;
          for (const s of h.shares) {
            const sHidden = s.id >= 0 && !shareEnabled[s.id];
            rows.push(`<tr class="h-share${s.findings ? "" : " h-zero"}${sHidden ? " h-hidden" : ""}">
              <td class="h-name h-sub"><span class="h-mono">${escapeHtml(sharePart(s.label))}</span>${s.comment ? ` <span class="hosts-comment">(${escapeHtml(s.comment)})</span>` : ""}${s.admin ? ` <span class="h-badge h-badge-share" title="Admin share: reading it normally needs local admin rights">admin share</span>` : ""}${sHidden ? ` <span class="h-tag" title="Hidden in the table (Share filter)">hidden</span>` : ""}</td>
              <td class="h-num h-dim">${s.listed ? "" : "not in share list"}</td>
              <td class="h-num"><b>${nf(s.findings)}</b></td>${sevCells(s.sev)}
              <td class="h-num">${nf(s.reviewed)}</td><td class="h-num">${nf(s.flagged)}</td>
              <td class="h-act">${s.findings && s.id >= 0 ? `<button type="button" class="h-only" data-share-id="${s.id}" title="Show only this share in the table">Show only</button>` : s.id >= 0 ? SHOW_ONLY_GHOST : ""}${s.id >= 0
                ? `<button type="button" class="h-hide" data-share-id="${s.id}"${sHidden ? ` data-unhide="1" title="Show this share's findings in the table again">Unhide` : ` title="Hide this share's findings in the table">Hide`}</button>` : ""}</td>
            </tr>`);
          }
        }
        if (listed.length > rendered) {
          rows.push(`<tr><td colspan="${COLS.length}" class="h-more h-dim">&#8230; and ${nf(listed.length - rendered)} more hosts (type to narrow the list; Export includes them)</td></tr>`);
        }
        table.tBodies[0].innerHTML = rows.join("");
      }

      const isOpen = () => modal.classList.contains("open");
      function open() {
        modal.classList.add("open");
        modal.setAttribute("aria-hidden", "false");
        recount();
        search.focus();
      }
      function close() {
        closeExport();
        modal.classList.remove("open");
        modal.setAttribute("aria-hidden", "true");
      }
      // ---- Export menu: what (content) x format, then Copy or Download. The last choice is
      // remembered in this browser. Exports cover every listed host (not only the rendered rows).
      const exportWrap = document.getElementById("hosts-export");
      const exportBtn = document.getElementById("hosts-export-btn");
      const exportPanel = document.getElementById("hosts-export-panel");
      const exportInfo = document.getElementById("hosts-export-info");
      const exportMatch = document.getElementById("hx-match");     // mirrors "Match current filters"
      const exportFilters = document.getElementById("hx-filters"); // which filters the table has
      const EXPORT_KEY = "snaffler_hosts_export";
      const EXPORT_FILE = { hosts: "hosts", shares: "shares", hostCounts: "hosts_counts", shareCounts: "hosts_shares_counts" };
      const picked = name => exportPanel.querySelector(`input[name="${name}"]:checked`).value;
      try {
        const saved = JSON.parse(localStorage.getItem(EXPORT_KEY) || "null");
        for (const [name, value] of Object.entries(saved || {})) {
          const input = exportPanel.querySelector(`input[name="${name}"][value="${CSS.escape(String(value))}"]`);
          if (input) input.checked = true;
        }
      } catch {}

      function exportNow() {
        if (typingTimer) render(); // export what the search box says, even right after typing
        const query = search.value.trim().toLowerCase();
        const content = picked("hx-content"), format = picked("hx-format");
        return { content, format, query, data: buildHostsExport(listed, content, query, match.checked) };
      }
      // The table's filters in a few words (for "Respect the table's filters")
      function describeTableFilters() {
        const f = filterControls ? filterControls.summary() : null;
        if (!f) return "";
        const parts = [];
        if (f.search) parts.push(`search "${f.search}"`);
        if (f.severity.on < f.severity.total) parts.push(f.severity.names.join(" / ") || "no severity");
        if (f.year.on < f.year.total) parts.push(`years ${f.year.on} of ${f.year.total}`);
        if (f.extension.on < f.extension.total) parts.push(`extensions ${f.extension.on} of ${f.extension.total}`);
        if (f.share.on < f.share.total) parts.push(`shares ${nf(f.share.on)} of ${nf(f.share.total)}`);
        if (f.flagged) parts.push("flagged only");
        if (f.hideDone) parts.push("reviewed hidden");
        return parts.length
          ? `Table filters: ${parts.join(", ")} (${nf(view.length)} of ${nf(rowCount)} findings)`
          : "No filters are set in the table: leaves out hosts and shares without findings";
      }
      function updateExportInfo() {
        const { content, query, data } = exportNow();
        exportMatch.checked = match.checked;
        exportFilters.textContent = describeTableFilters();
        const what = content === "hosts" ? `${nf(data.rows.length)} host names`
          : content === "shares" ? `${nf(data.rows.length)} share paths`
          : content === "hostCounts" ? `${nf(data.rows.length)} hosts`
          : `${nf(data.rows.length)} shares on ${nf(data.nested.length)} hosts`;
        const scope = match.checked ? "with matching findings" : "incl. those without findings";
        exportInfo.textContent = `${what} ${scope}${adminOnly.checked ? ", admin hosts only" : ""}${query ? `, for the search "${search.value.trim()}"` : ""}`;
      }
      function openExport() {
        const r = exportBtn.getBoundingClientRect(); // fixed position: the window clips overflow
        exportPanel.style.top = `${Math.round(r.bottom + 6)}px`;
        exportPanel.style.right = `${Math.round(document.documentElement.clientWidth - r.right)}px`;
        exportPanel.style.maxHeight = `${Math.max(160, Math.round(window.innerHeight - r.bottom - 18))}px`;
        exportPanel.hidden = false;
        exportBtn.setAttribute("aria-expanded", "true");
        updateExportInfo();
        exportPanel.querySelector('input[name="hx-content"]:checked').focus();
      }
      function closeExport(focusButton = false) {
        if (exportPanel.hidden) return;
        exportPanel.hidden = true;
        exportBtn.setAttribute("aria-expanded", "false");
        if (focusButton) exportBtn.focus();
      }
      function flash(btn, text) {
        clearTimeout(btn._flash);
        btn.textContent = text;
        btn._flash = setTimeout(() => { btn.textContent = btn.dataset.label; }, 1200);
      }
      function runExport(action, btn) {
        const { content, format, data } = exportNow();
        const text = formatHostsExport(data, format);
        if (action === "copy") { copyToClipboard(text); flash(btn, "Copied"); return; }
        // Download: CSV gets a UTF-8 BOM so Excel reads non-ASCII names and comments correctly
        const fmt = HOSTS_EXPORT_FORMATS[format];
        const body = (format === "csv" ? String.fromCharCode(0xFEFF) : "") + text + "\n";
        downloadTextFile(`${reportBaseName()}_${EXPORT_FILE[content]}.${fmt.ext}`, body, fmt.type);
        flash(btn, "Downloaded");
      }

      exportBtn.addEventListener("click", () => { if (exportPanel.hidden) openExport(); else closeExport(); });
      // Same state as "Match current filters": the view recounts behind the menu (runs before the
      // panel's change handler below, which then updates the info line)
      exportMatch.addEventListener("change", () => {
        match.checked = exportMatch.checked;
        recount();
      });
      exportPanel.addEventListener("change", () => {
        try { localStorage.setItem(EXPORT_KEY, JSON.stringify({ "hx-content": picked("hx-content"), "hx-format": picked("hx-format") })); } catch {}
        updateExportInfo();
      });
      for (const btn of exportPanel.querySelectorAll("[data-export]")) {
        btn.dataset.label = btn.textContent;
        btn.addEventListener("click", () => runExport(btn.dataset.export, btn));
      }
      document.addEventListener("mousedown", e => { if (!exportPanel.hidden && !exportWrap.contains(e.target)) closeExport(); });
      window.addEventListener("resize", () => closeExport());

      openBtn.addEventListener("click", open);
      document.getElementById("hosts-close").addEventListener("click", close);
      modal.addEventListener("click", e => { if (e.target === modal) close(); });
      document.addEventListener("keydown", e => {
        if (e.key !== "Escape" || !isOpen()) return;
        if (!exportPanel.hidden) closeExport(true); else close(); // Escape closes the menu first
      });
      search.addEventListener("input", () => {
        clearTimeout(typingTimer);
        typingTimer = setTimeout(render, 150);
      });
      match.addEventListener("change", () => recount());

      table.addEventListener("click", e => {
        const th = e.target.closest("th[data-key]");
        if (th) {
          const key = th.dataset.key;
          if (sortKey === key) sortAsc = !sortAsc; else { sortKey = key; sortAsc = key === "host"; }
          sorted = null;
          render();
          return;
        }
        const toggle = e.target.closest("[data-toggle]");
        if (toggle) {
          const key = toggle.dataset.toggle;
          if (expanded.has(key)) expanded.delete(key); else expanded.add(key);
          render();
          return;
        }
        const btn = e.target.closest(".h-only, .h-hide");
        if (btn && filterControls) {
          const ids = btn.dataset.host
            ? (listed.find(h => h.key === btn.dataset.host) || { shareIds: [] }).shareIds
            : [Number(btn.dataset.shareId)];
          if (btn.classList.contains("h-only")) {
            filterControls.showOnlyShares(ids);
            close();
            return;
          }
          // Hide / Unhide: the window stays open (hide several noisy hosts in a row)
          filterControls.setSharesShown(ids, btn.dataset.unhide === "1");
          if (match.checked) recount(true); else render();
          // The row was re-rendered: keep the keyboard focus on its Hide / Unhide button
          const sel = btn.dataset.host ? `.h-hide[data-host="${CSS.escape(btn.dataset.host)}"]` : `.h-hide[data-share-id="${btn.dataset.shareId}"]`;
          table.querySelector(sel)?.focus();
        }
      });
    }

    // ----------------------------
    // Help window: "?" button or the ? key (not while typing in a field)
    // ----------------------------
    function wireHelp() {
      const modal = document.getElementById("help-modal");
      const openBtn = document.getElementById("show-help");
      if (!modal || !openBtn) return;
      const isOpen = () => modal.classList.contains("open");
      const open = () => { modal.classList.add("open"); modal.setAttribute("aria-hidden", "false"); };
      const close = () => { modal.classList.remove("open"); modal.setAttribute("aria-hidden", "true"); };
      const typing = el => !!el && (el.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName) && el.type !== "checkbox");

      openBtn.addEventListener("click", open);
      document.getElementById("help-close").addEventListener("click", close);
      modal.addEventListener("click", e => { if (e.target === modal) close(); });
      document.addEventListener("keydown", e => {
        if (e.key === "Escape" && isOpen()) { close(); return; }
        if (e.key === "?" && !e.ctrlKey && !e.altKey && !e.metaKey && !typing(document.activeElement)) {
          e.preventDefault();
          open();
        }
      });
    }

    // ----------------------------
    // Filtering + sorting (build view[])
    // ----------------------------
    function applyAll() {
      requestFacetCounts();
      view = [];
      const searchText = searchQ ? getSearchText() : null;

      for (let i = 0; i < rowCount; i++) {
        const r = data[i];

        if (!selectedSeverities.has(r.severity)) continue;
        if (selectedYears && !selectedYears.has(rowYear[i])) continue;
        if (selectedExtensions && !selectedExtensions.has(rowExtKey[i])) continue;
        if (!shareEnabled[rowShareId[i]]) continue;
        if (filterCheckOnly && !r.check) continue;
        if (filterHideDone && r.done) continue;
        if (searchText && !searchText[i].includes(searchQ)) continue;

        view.push(i);
      }

      // Compare two rows by the chosen column (direction applied); 0 = tie
      const dir = (sortDir === "asc") ? 1 : -1;
      let compareCol;
      if (sortCol === "modified") {
        compareCol = (a, b) => (rowTime[a] - rowTime[b]) * dir;
      } else if (sortCol === "severity") {
        compareCol = (a, b) => (rowSevRank[a] - rowSevRank[b]) * dir;
      } else if (sortCol === "check" || sortCol === "done") {
        // asc: checked rows first
        compareCol = (a, b) => {
          const va = !!data[a][sortCol], vb = !!data[b][sortCol];
          return (va === vb) ? 0 : (va ? -1 : 1) * dir;
        };
      } else {
        const ranks = getColumnRanks(sortCol);
        compareCol = (a, b) => (ranks[a] - ranks[b]) * dir;
      }

      if (severityPrimary) {
        // Severity groups stay together; the chosen column sorts within each group
        view.sort((a, b) => (rowSevRank[a] - rowSevRank[b]) || compareCol(a, b));
      } else {
        // Global sort; ties fall back to severity, then newest first
        view.sort((a, b) => compareCol(a, b) || (rowSevRank[a] - rowSevRank[b]) || (rowTime[b] - rowTime[a]));
      }

      const totalPages = Math.max(1, Math.ceil(view.length / pageSize));
      page = Math.min(Math.max(page, 1), totalPages);

      renderPage();
      updatePager();
      updateProgressSummary();
      updateBulkBar();
      updateSortIndicators();
    }

    // Arrows in the table header (CSS draws them from data-sort) and the "Reset sort" button.
    // Default order: severity is the main sort, modified (dimmed arrow) sorts within each group.
    function updateSortIndicators() {
      document.querySelectorAll("#loot-table thead th[data-col]").forEach(th => {
        const col = th.dataset.col;
        let dir = null, secondary = false;
        if (severityPrimary && col === "severity") dir = "asc";
        if (col === sortCol) {
          dir = sortDir;
          secondary = severityPrimary && col !== "severity";
        }
        if (dir) th.dataset.sort = dir; else delete th.dataset.sort;
        th.classList.toggle("sort-secondary", secondary);
        if (dir && !secondary) th.setAttribute("aria-sort", dir === "asc" ? "ascending" : "descending");
        else th.removeAttribute("aria-sort");
      });

      const reset = document.getElementById("resetSort");
      if (reset) {
        reset.hidden = severityPrimary === DEFAULT_SORT.severityPrimary && sortCol === DEFAULT_SORT.col && sortDir === DEFAULT_SORT.dir;
      }
    }

    // ----------------------------
    // Render current page
    // ----------------------------
    function renderPage() {
      const tbody = document.getElementById("loot-body");

      const start = (page - 1) * pageSize;
      const end = Math.min(view.length, start + pageSize);

      // Build the whole page as one HTML string: a single innerHTML assignment is much
      // cheaper than creating rows one by one. Checkboxes use one delegated handler (see below).
      const rows = [];

      for (let k = start; k < end; k++) {
        const idx = view[k];
        const r = data[idx];

        const sevHtml = escapeHtml(r.severity);
        const ruleHtml = highlightSearchEscaped(escapeHtml(r.rule), searchQ);
        const keywordHtml = highlightSearchEscaped(escapeHtml(r.keyword), searchQ);
        const modHtml = escapeHtml(r.modified);
        const uncHtml = highlightSearchEscaped(escapeHtml(r.unc), searchQ);
        const extHtml = highlightSearchEscaped(escapeHtml(r.extension), searchQ);

        // content: keep keyword highlight, then also apply search highlight on top
        const rawContent = readableMode ? makeReadablePreviewText(r.content) : String(r.content ?? "");
        const contentKeyHtml = highlightKeyword(rawContent, r.keyword);
        const contentHtml = highlightSearchEscaped(contentKeyHtml, searchQ);

        // row classes based on saved state
        const rowClass = `${r.check ? "flagged" : ""} ${r.done ? "done" : ""}`.trim();

        rows.push(`<tr class="${rowClass}">
          <td><input type="checkbox" class="chk-check" title="Flag" data-idx="${idx}" ${r.check ? "checked" : ""}></td>
          <td><input type="checkbox" class="chk-done"  title="Reviewed" data-idx="${idx}" ${r.done ? "checked" : ""}></td>
          <td>${sevHtml}</td>
          <td>${ruleHtml}</td>
          <td>${keywordHtml}</td>
          <td>${modHtml}</td>
          <td>${uncHtml}</td>
          <td>${extHtml}</td>
          <td>${actionsHtml(r.unc)}</td>
          <td>${contentHtml}</td>
        </tr>`);
      }

      tbody.innerHTML = rows.join("");

      colorSeverityVisible();
    }

    function updatePager() {
      const totalPages = getTotalPages();
      const fmt = n => n.toLocaleString();
      const setText = (id, text) => { const el = document.getElementById(id); if (el) el.textContent = text; };
      const start = view.length ? (page - 1) * pageSize + 1 : 0;
      const end = Math.min(view.length, page * pageSize);
      const range = view.length ? `${fmt(start)}\u2013${fmt(end)} of ${fmt(view.length)}` : "no rows";

      // Toolbar: "< Page [n] of N >  1-500 of 2,500"; the pager below the table shows the same
      setText("pageTotal", "of " + fmt(totalPages));
      setText("pageRange", range);
      setText("pageInfoBottom", `Page ${fmt(page)} of ${fmt(totalPages)} \u00B7 ${range}`);
      for (const [prevId, nextId] of [["prevPage", "nextPage"], ["prevPageBottom", "nextPageBottom"]]) {
        const prev = document.getElementById(prevId);
        if (prev) prev.disabled = (page <= 1);
        const next = document.getElementById(nextId);
        if (next) next.disabled = (page >= totalPages);
      }

      // The bottom pager is only useful with more than one page
      const bottom = document.getElementById("pager-bottom");
      if (bottom) bottom.hidden = (totalPages <= 1);

      syncPageJumpUi();
    }

    // ----------------------------
    // Counts: header (this report's files per severity + review progress) and the
    // "Visible files" line (same counts for the rows matching the filters).
    // Recounted after every change: one pass over the rows, ~1-2 ms for 100k.
    // ----------------------------
    const SEV_NAMES = ["Black", "Red", "Yellow", "Green"];

    function updateProgressSummary() {
      let done = 0, flagged = 0;
      const totalBySev = [0, 0, 0, 0], doneBySev = [0, 0, 0, 0];
      for (let i = 0; i < rowCount; i++) {
        const r = data[i], s = rowSevRank[i];
        if (r.done) done++;
        if (r.check) flagged++;
        if (s < 4) {
          totalBySev[s]++;
          if (r.done) doneBySev[s]++;
        }
      }

      const fmt = n => n.toLocaleString();
      const setText = (id, text) => { const el = document.getElementById(id); if (el) el.textContent = text; };

      // Header numbers describe this report (the parser writes the whole input's counts,
      // which is wrong for split reports)
      setText("hdr-files", fmt(rowCount));
      SEV_NAMES.forEach((name, s) => setText(`hdr-count-${name.toLowerCase()}`, fmt(totalBySev[s])));
      setText("ji-findings", fmt(rowCount));
      SEV_NAMES.forEach((name, s) => setText(`ji-count-${name.toLowerCase()}`, fmt(totalBySev[s])));

      const pct = rowCount ? Math.floor(done * 100 / rowCount) : 0;
      setText("hdr-reviewed-count", `${fmt(done)}/${fmt(rowCount)} (${pct}%)`);
      setText("hdr-flagged-count", fmt(flagged));

      // The counters toggle the matching status filter; highlight them while it is on
      const reviewedBtn = document.getElementById("hdr-reviewed");
      if (reviewedBtn) {
        reviewedBtn.title = SEV_NAMES.map((name, s) => `${name} ${fmt(doneBySev[s])}/${fmt(totalBySev[s])}`).join(" \u00B7 ") +
          `\nClick: ${filterHideDone ? "show" : "hide"} reviewed (\u2713) rows`;
        reviewedBtn.classList.toggle("active", filterHideDone);
      }
      const flaggedBtn = document.getElementById("hdr-flagged");
      if (flaggedBtn) {
        flaggedBtn.title = `Click: ${filterCheckOnly ? "show all rows" : "show flagged (\u2605) rows only"}`;
        flaggedBtn.classList.toggle("active", filterCheckOnly);
      }

      let viewDone = 0, viewFlagged = 0;
      for (const i of view) {
        if (data[i].done) viewDone++;
        if (data[i].check) viewFlagged++;
      }
      setText("row-count",
        `Visible files: ${fmt(view.length)} of ${fmt(rowCount)} \u00B7 ${fmt(viewDone)} reviewed \u00B7 ${fmt(viewFlagged)} flagged`);
    }


    function getTotalPages() {
      return Math.max(1, Math.ceil(view.length / pageSize));
    }

    function syncPageJumpUi() {
      const input = document.getElementById("pageJump");
      if (!input) return;

      input.max = String(getTotalPages());

      // The box shows the current page; leave it alone while the user is typing in it
      if (document.activeElement !== input) input.value = String(page);
    }

    function gotoPage(n) {
      const total = getTotalPages();
      const next = Math.min(Math.max(parseInt(n, 10) || 1, 1), total);
      if (next === page) {
        syncPageJumpUi();
        return;
      }

      page = next;
      renderPage();
      updatePager();
      syncPageJumpUi();
    }

    function wirePageJump() {
      const input = document.getElementById("pageJump");
      if (!input) return;

      // Type a page number and press Enter or leave the box (out-of-range numbers go to the
      // first/last page; an empty box keeps the current page)
      const jump = () => {
        if (input.value.trim() !== "") gotoPage(input.value);
        input.value = String(page);
      };
      input.addEventListener("keydown", (e) => {
        if (e.key === "Enter") {
          jump();
          input.select();
          e.preventDefault();
        }
      });
      input.addEventListener("blur", jump);
      input.addEventListener("focus", () => input.select());

      syncPageJumpUi();
    }


    // ----------------------------
    // Sorting + paging controls
    // ----------------------------
    document.querySelectorAll("#loot-table thead th").forEach(th => {
      th.style.cursor = "pointer";
      th.addEventListener("click", () => {
        const col = th.getAttribute("data-col");
        if (!col) return;
        if (col === "actions") return;

        const mapped = (col === "content") ? "content" : col;

        if (sortCol === mapped) {
          sortDir = (sortDir === "asc") ? "desc" : "asc";
        } else {
          sortCol = mapped;
          sortDir = (sortCol === "modified") ? "desc" : "asc";
        }

        severityPrimary = false;
        page = 1;
        applyAll();
      });
    });

    document.getElementById("resetSort").addEventListener("click", () => {
      sortCol = DEFAULT_SORT.col;
      sortDir = DEFAULT_SORT.dir;
      severityPrimary = DEFAULT_SORT.severityPrimary;
      page = 1;
      applyAll();
    });

    document.getElementById("prevPage").addEventListener("click", () => {
      gotoPage(page - 1);
    });

    document.getElementById("nextPage").addEventListener("click", () => {
      gotoPage(page + 1);
    });

    // Bottom pager: change page, then scroll to the table top so the new page starts at row 1
    function scrollToTableTop() {
      const table = document.getElementById("loot-table");
      if (!table) return;
      // The report header and the toolbar are sticky and cover the top of the window
      const covered = ["report-header", "pager"].map(id => document.getElementById(id));
      const offset = covered.reduce((sum, el) => sum + (el ? el.getBoundingClientRect().height : 0), 0);
      window.scrollTo({ top: table.getBoundingClientRect().top + window.scrollY - offset });
    }

    document.getElementById("prevPageBottom").addEventListener("click", () => {
      gotoPage(page - 1);
      scrollToTableTop();
    });

    document.getElementById("nextPageBottom").addEventListener("click", () => {
      gotoPage(page + 1);
      scrollToTableTop();
    });

    document.getElementById("pageSize").addEventListener("change", (e) => {
      pageSize = parseInt(e.target.value, 10);
      page = 1;
      applyAll();
    });

    // ----------------------------
    // Keyboard nav (checkbox columns)
    // ----------------------------
    document.addEventListener("keydown", (event) => {
      const active = document.activeElement;
      if (!active || active.type !== "checkbox") return;

      const td = active.closest("td");
      const tr = active.closest("tr");
      if (!td || !tr) return;

      const colIndex = td.cellIndex;
      let targetRow = null;

      if (event.key === "ArrowUp" || event.key.toLowerCase() === "w") targetRow = tr.previousElementSibling;
      if (event.key === "ArrowDown" || event.key.toLowerCase() === "s") targetRow = tr.nextElementSibling;

      if (targetRow) {
        const targetCb = targetRow.cells[colIndex]?.querySelector("input[type='checkbox']");
        if (targetCb) targetCb.focus();
        event.preventDefault();
        return;
      }

      if (event.key === "ArrowLeft" || event.key.toLowerCase() === "a") {
        const checkCb = tr.cells[0]?.querySelector("input[type='checkbox']");
        if (checkCb) checkCb.focus();
        event.preventDefault();
        return;
      }

      if (event.key === "ArrowRight" || event.key.toLowerCase() === "d") {
        const doneCb = tr.cells[1]?.querySelector("input[type='checkbox']");
        if (doneCb) doneCb.focus();
        event.preventDefault();
        return;
      }

      if (event.key === " ") {
        active.checked = !active.checked;
        active.dispatchEvent(new Event("change", { bubbles: true }));
        event.preventDefault();
      }

      // 1 = toggle flag, 2 = toggle done
      if (event.key === "1" || event.key === "2") {
        const tr = active.closest("tr");
        if (!tr) return;

        const targetCol = (event.key === "1") ? 0 : 1; // 0=check, 1=done
        const targetCb = tr.cells[targetCol]?.querySelector("input[type='checkbox']");
        if (!targetCb) return;

        targetCb.checked = !targetCb.checked;
        targetCb.dispatchEvent(new Event("change", { bubbles: true }));
        targetCb.focus();

        event.preventDefault();
        return;
      }
    });

    // ----------------------------
    // One-time wiring (event delegation for row checkboxes and actions)
    // ----------------------------
    if (!actionsWired) {
      actionsWired = true;
      const tbody = document.getElementById("loot-body");

      // Row checkboxes (flagged / done): one handler for all rows
      tbody.addEventListener("change", (e) => {
        const cb = e.target;
        const isCheck = cb.classList.contains("chk-check");
        const isDone = cb.classList.contains("chk-done");
        if (!isCheck && !isDone) return;

        const i = parseInt(cb.dataset.idx, 10);
        if (isCheck) data[i].check = cb.checked;
        else data[i].done = cb.checked;

        const tr = cb.closest("tr");
        if (tr) tr.classList.toggle(isCheck ? "flagged" : "done", cb.checked);

        queueSaveMarks([i]);
        forgetBulkUndo();
        if ((isCheck && filterCheckOnly) || (isDone && filterHideDone)) applyAll();
        else {
          updateProgressSummary();
          requestFacetCounts();
        }
      });

      tbody.addEventListener("click", (e) => {
        const btn = e.target.closest(".act");
        if (!btn) return;
        if (btn.tagName.toLowerCase() === "a") return;

        const wrap = btn.closest(".row-actions");
        if (!wrap) return;

        const unc = wrap.getAttribute("data-unc") || "";
        const parent = wrap.getAttribute("data-parent") || "";

        if (btn.classList.contains("act-copy-unc")) {
          copyToClipboard(unc);
          flashCopied(btn);
        }
        if (btn.classList.contains("act-copy-parent")) {
          copyToClipboard(parent);
          flashCopied(btn);
        }
      });
    }

    // ----------------------------
    // Init
    // ----------------------------
    initTheme();
    initReadableMode();
    wireHeader();
    loadProgressFromLocalStorage();
    loadCols();
    applyColsToTable();
    wireColumnsUi();
    buildFilterMenu();
    wirePageJump();
    wireBulkBar();
    wireToolbar();
    wireHostsOverview();
    wireHelp();
    applyAll();
  });
</script>

'@

# ---------------- CSS ----------------

$css = @"
<style>
  .progress-feedback { margin: 8px 0; padding: 8px 12px; border: 1px solid currentColor; border-radius: 4px; font-size: 13px; }
  .progress-feedback[hidden] { display: none; }
  #progress-feedback[data-state="error"], #browser-save-warning { color: #db9c32; }
  html[data-theme="light"] #progress-feedback[data-state="error"],
  html[data-theme="light"] #browser-save-warning { color: #8a4b00; }
  /* Theme hint for native controls */
  :root { 
    color-scheme: dark;
    --report-header-offset: 64px; /* adjust once to match real header height */
  }
  html[data-theme="dark"] { color-scheme: dark; }
  html[data-theme="light"] { color-scheme: light; }

  /* =========================
     Base / Typography
     ========================= */
  body {
    background-color: #121212;
    color: #E0E0E0;
    font-family: Arial, Helvetica, sans-serif;
    font-size: 14px;
    margin: 0;
    padding: 0;
  }

  h1,
  h2 {
    color: #BB86FC;
  }

  /* =========================
     Buttons / Inputs
     ========================= */
  button {
    background-color: rgb(106, 145, 230);
    border: none;
    color: #fff;
    padding: 10px 10px;
    text-align: center;
    display: inline-block;
    font-size: 12px;
    margin: 5px 2px;
    cursor: pointer;
    border-radius: 5px;
    transition: background-color 0.3s, transform 0.2s;
  }

  button:hover {
    background-color: rgb(74, 124, 231);
    transform: scale(1.05);
  }

  button:active {
    background-color: rgb(52, 110, 235);
    transform: scale(0.98);
  }

  input[type="checkbox"] {
    width: 14px;
    height: 14px;
    margin: 4px;
    background-color: #fff;
    border: 2px solid #ccc;
    border-radius: 3px;
    cursor: pointer;
  }

  /* Generic icon helper (used outside of row-actions too) */
  .icon {
    font-size: 20px;
    line-height: 1;
    display: inline-block;
    width: 24px;
    height: 24px;
    text-align: center;
  }

  .icon:hover {
    transform: scale(1.2);
    transition: transform 0.2s ease, color 0.2s ease;
  }

  /* =========================
     Sticky report header
     ========================= */
  #report-header {
    position: sticky;
    top: 0;
    z-index: 3000;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    padding: 12px 14px;
    border-bottom: 1px solid #333;
    background: rgba(18, 18, 18, 0.92);
    backdrop-filter: blur(6px);
  }

  .hdr-left {
    display: flex;
    flex-direction: column;
    gap: 4px;
    min-width: 280px;
  }

  .hdr-title {
    display: flex;
    align-items: baseline;
    gap: 10px;
    font-size: 18px;
    font-weight: 800;
    color: inherit;
  }

  .hdr-name {
    font-size: 18px;
    font-weight: 900;
  }

  .hdr-sub {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 8px;
    font-size: 12px;
    opacity: 0.9;
  }

  .hdr-meta { white-space: nowrap; }
  .hdr-dot { opacity: 0.5; }

  /* Review progress counters in the header (click toggles the matching status filter) */
  .hdr-chip {
    background: none;
    border: 1px solid transparent;
    border-radius: 6px;
    color: inherit;
    font-size: inherit;
    padding: 1px 6px;
    margin: 0;
    cursor: pointer;
  }

  .hdr-chip:hover,
  .hdr-chip:active {
    background: rgba(255, 255, 255, 0.08);
    transform: none;
  }

  .hdr-chip.active {
    border-color: rgba(255, 235, 59, 0.6);
    background: rgba(255, 235, 59, 0.12);
  }

  html[data-theme="light"] .hdr-chip:hover,
  html[data-theme="light"] .hdr-chip:active { background: rgba(0, 0, 0, 0.06); }

  html[data-theme="light"] .hdr-chip.active {
    border-color: rgba(180, 140, 0, 0.7);
    background: rgba(255, 235, 59, 0.35);
  }

  .hdr-right {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
    justify-content: flex-end;
  }

  #show-help { min-width: 36px; font-weight: 700; }

  /* Progress menu in the header (opened and closed by the toolbar menu code): plain menu items
     instead of the header's filled buttons */
  .hdr-menu .tb-menu-panel { right: 2px; min-width: 290px; } /* 2px: the header buttons' side margin */
  .hdr-menu .tb-menu-note { max-width: 300px; line-height: 1.45; }
  .hdr-menu .tb-menu-panel button {
    width: 100%;
    margin: 0;
    padding: 7px 10px;
    border-radius: 3px;
    background: none;
    color: inherit;
    font-size: 13px;
    text-align: left;
    white-space: nowrap;
  }
  .hdr-menu .tb-menu-panel button:hover,
  .hdr-menu .tb-menu-panel button:active { background: var(--fb-hover); transform: none; }
  .hdr-menu .tb-menu-panel button:disabled { background: none; opacity: 0.45; cursor: default; }
  .hdr-menu .tb-menu-panel button.hdr-danger:hover { color: #ff6b6b; } /* Reset marks */
  html[data-theme="light"] .hdr-menu .tb-menu-panel button.hdr-danger:hover { color: #c62828; }

  /* Severity mini-colors in header */
  .hdr-sub .sev.black { color: #fff; }
  .hdr-sub .sev.red { color: #ff6b6b; }
  .hdr-sub .sev.yellow { color: #f1c40f; }
  .hdr-sub .sev.green { color: #2ecc71; }

  /* The table header sticks below the report header and the pinned toolbar */
  th {
    top: calc(var(--tb-top, var(--report-header-offset)) + var(--tb-h, 0px));
    z-index: 2000; /* keep above rows but below the toolbar and the report header */
  }

  /* =========================
     Filter bar
     ========================= */
  :root {
    --fb-surface: #1c1c1c;
    --fb-surface-hover: #2a2a2a;
    --fb-line: #474747;
    --fb-text-off: #8c8c8c;
    --fb-dim: rgba(224, 224, 224, 0.6);
    --fb-hover: rgba(255, 255, 255, 0.08);
    --fb-accent: rgb(106, 145, 230);
    --fb-accent-strong: rgb(74, 124, 231);
    --fb-accent-soft: rgba(106, 145, 230, 0.16);
    --fb-panel: #1b1b1b;
    --fb-shadow: 0 12px 32px rgba(0, 0, 0, 0.55);
    --fb-tag: #262b36;
    --fb-tag-line: #3d4759;
  }

  html[data-theme="light"] {
    --fb-surface: #f6f6f6;
    --fb-surface-hover: #e6e6e6;
    --fb-line: #bdbdbd;
    --fb-text-off: #555;
    --fb-dim: rgba(0, 0, 0, 0.55);
    --fb-hover: rgba(0, 0, 0, 0.06);
    --fb-accent-soft: rgba(106, 145, 230, 0.14);
    --fb-panel: #ffffff;
    --fb-shadow: 0 12px 32px rgba(0, 0, 0, 0.18);
    --fb-tag: #e8edf7;
    --fb-tag-line: #b8c5de;
  }

  #filter-menu {
    margin: 10px 0 14px 0;
    padding: 8px 10px;
    border: 1px solid #333;
    border-radius: 10px;
    background: rgba(255, 255, 255, 0.02);
  }

  .fb-bar { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
  .fb-grow { flex: 1; }

  #filter-menu .fb-btn {
    margin: 0;
    padding: 6px 10px;
    font-size: 12px;
    line-height: 1.2;
    border-radius: 4px;
  }
  #filter-menu .fb-btn:hover,
  #filter-menu .fb-btn:active { transform: none; }

  #filter-menu .fb-link { padding: 2px 6px; background: none; color: var(--fb-accent); }
  #filter-menu .fb-link:hover { background: none; text-decoration: underline; }

  #filter-menu .fb-reset { border: 1px solid var(--fb-line); background: none; color: var(--fb-accent); }
  #filter-menu .fb-reset:hover { background: var(--fb-accent-soft); }

  /* Search with an inline clear button */
  .fb-searchwrap {
    position: relative;
    display: flex;
    align-items: center;
    flex: 1 1 260px;
    min-width: 200px;
    max-width: 460px;
  }
  #filter-menu input.fb-search {
    width: 100%;
    min-width: 0;
    box-sizing: border-box;
    padding: 7px 30px 7px 10px;
    border: 1px solid var(--fb-line);
    border-radius: 4px;
    background: var(--fb-surface);
    color: inherit;
    font-size: 13px;
    outline: none;
  }
  #filter-menu input.fb-search:focus { border-color: var(--fb-accent); box-shadow: 0 0 0 2px var(--fb-accent-soft); }
  #filter-menu .fb-clear { position: absolute; right: 3px; padding: 4px 7px; background: none; color: var(--fb-dim); }
  #filter-menu .fb-clear:hover { background: var(--fb-hover); color: inherit; }

  /* Severity and status toggles: segmented button groups */
  .fb-seg { display: flex; }
  .fb-seg-item {
    position: relative;
    display: inline-flex;
    align-items: center;
    gap: 6px;
    margin-left: -1px;
    padding: 5px 11px;
    border: 1px solid var(--fb-line);
    background: var(--fb-surface);
    color: var(--fb-text-off);
    font-size: 13px;
    line-height: 1.25;
    white-space: nowrap;
    cursor: pointer;
    user-select: none;
  }
  .fb-seg-item:first-child { margin-left: 0; border-radius: 4px 0 0 4px; }
  .fb-seg-item:last-child { border-radius: 0 4px 4px 0; }
  .fb-seg-item:hover { background: var(--fb-surface-hover); color: inherit; }
  .fb-seg-item > input {
    position: absolute;
    width: 1px;
    height: 1px;
    margin: 0;
    opacity: 0;
    pointer-events: none;
  }
  .fb-seg-item:has(> input:focus-visible) { z-index: 2; outline: 2px solid var(--fb-accent); outline-offset: 1px; }
  .fb-seg-item .facet-count { font-size: 11px; opacity: 0.75; }
  .fb-seg-item.facet-zero .facet-count { opacity: 0.4; }

  /* A selected severity is filled with its colour (the header's B / R / Y / G colours, darkened) */
  .fb-sev-black  { --sev-fill: #3a3a3a; --sev-line: #5c5c5c; }
  .fb-sev-red    { --sev-fill: #8a2c2c; --sev-line: #8a2c2c; }
  .fb-sev-yellow { --sev-fill: #806614; --sev-line: #806614; }
  .fb-sev-green  { --sev-fill: #1f6e42; --sev-line: #1f6e42; }
  html[data-theme="light"] .fb-sev-black { --sev-fill: #444; --sev-line: #444; }
  .fb-seg-item[class*="fb-sev-"]:has(> input:checked) {
    z-index: 1;
    border-color: var(--sev-line);
    background: var(--sev-fill);
    color: #fff;
  }
  .fb-status:has(> input:checked) {
    z-index: 1;
    border-color: var(--fb-accent-strong);
    background: var(--fb-accent);
    color: #fff;
  }

  /* Dropdown buttons (look like select boxes) and their panels */
  .fb-dd { position: relative; }
  #filter-menu .fb-dd-btn {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    padding: 5px 9px;
    border: 1px solid var(--fb-line);
    background: var(--fb-surface);
    color: inherit;
    font-size: 13px;
  }
  #filter-menu .fb-dd-btn:hover { background: var(--fb-surface-hover); }
  #filter-menu .fb-dd-btn.fb-filtered,
  #filter-menu .fb-dd-btn[aria-expanded="true"] { border-color: var(--fb-accent); }
  .fb-badge { font-size: 11px; opacity: 0.75; }
  .fb-filtered .fb-badge { opacity: 1; font-weight: 700; color: var(--fb-accent); }
  .fb-caret { font-size: 10px; opacity: 0.7; }

  .fb-panel {
    position: absolute;
    top: calc(100% + 6px);
    left: 0;
    z-index: 2600; /* above the sticky table header, below the report header */
    width: 440px;
    max-width: calc(100vw - 24px);
    box-sizing: border-box;
    padding: 10px 12px;
    border: 1px solid var(--fb-line);
    border-radius: 6px;
    background: var(--fb-panel);
    box-shadow: var(--fb-shadow);
  }
  .fb-panel[hidden] { display: none; }
  .fb-panel.fb-right { left: auto; right: 0; }
  .fb-panel-year { width: 380px; }
  .fb-panel-share { width: 560px; }
  .fb-panel-head { display: flex; align-items: center; gap: 2px; margin-bottom: 8px; }
  .fb-panel-title { font-size: 13px; font-weight: 700; }
  .fb-quick { display: flex; align-items: center; gap: 2px; margin-top: 8px; }
  .fb-hint { font-size: 11px; color: var(--fb-dim); }
  .fb-tip { margin-top: 8px; }

  /* Checkbox lists (years, extensions, shares) */
  #filter-menu input.fb-list-search {
    width: 100%;
    box-sizing: border-box;
    margin: 0 0 6px 0;
    padding: 5px 8px;
    border: 1px solid var(--fb-line);
    border-radius: 4px;
    background: var(--fb-surface);
    color: inherit;
    font-size: 12px;
    outline: none;
  }
  #filter-menu input.fb-list-search:focus { border-color: var(--fb-accent); }
  .fb-scroll { max-height: 300px; overflow: auto; padding-right: 4px; }
  .fb-list { display: grid; grid-template-columns: repeat(auto-fill, minmax(120px, 1fr)); gap: 1px 8px; }
  .fb-share-list { grid-template-columns: 1fr; }
  .fb-item {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
    padding: 2px 4px;
    border-radius: 4px;
    font-size: 13px;
    cursor: pointer;
  }
  .fb-item:hover { background: var(--fb-hover); }
  .fb-item input[type="checkbox"] { margin: 0; flex: none; }
  .fb-item-name { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .fb-item .facet-count { margin-left: auto; padding-left: 6px; font-size: 11px; opacity: 0.65; }
  .fb-item.facet-zero { opacity: 0.5; }

  /* Second line: visible row count + one removable tag per active filter */
  .fb-active { display: flex; align-items: center; gap: 8px 12px; flex-wrap: wrap; min-height: 22px; margin-top: 8px; }
  .fb-rowcount { font-size: 12px; opacity: 0.85; }
  .fb-tags { display: flex; gap: 6px; flex-wrap: wrap; }
  #filter-menu .fb-tag {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    padding: 2px 6px 2px 8px;
    border: 1px solid var(--fb-tag-line);
    border-radius: 3px;
    background: var(--fb-tag);
    color: inherit;
    font-size: 12px;
  }
  #filter-menu .fb-tag:hover { background: var(--fb-tag-line); }
  .fb-x { font-size: 10px; opacity: 0.8; }
  .fb-active .fb-facet-status { min-width: 0; margin-left: auto; }
  .fb-facet-status:empty { display: none; }

  /* =========================
     Table toolbar: pager, Mark menu, Columns / Unescape / Export / Reset (pinned below the header)
     ========================= */
  .tb { display: flex; align-items: center; gap: 8px 12px; flex-wrap: wrap; margin: 0 0 10px 0; padding: 0 2px; }
  .tb[hidden] { display: none; }
  .tb-group { display: inline-flex; align-items: center; gap: 6px; flex-wrap: wrap; }
  .tb-grow { flex: 1; }
  .tb-label,
  .tb-range { font-size: 12px; color: var(--fb-dim); white-space: nowrap; }
  .tb-range { margin: 0 6px 0 2px; font-variant-numeric: tabular-nums; }

  .tb button {
    margin: 0;
    padding: 5px 10px;
    border: 1px solid var(--fb-line);
    border-radius: 4px;
    background: var(--fb-surface);
    color: inherit;
    font-size: 13px;
    line-height: 1.25;
  }
  .tb button:hover { background: var(--fb-surface-hover); transform: none; }
  .tb button:active { transform: none; }
  .tb button:disabled { opacity: 0.4; cursor: default; background: var(--fb-surface); }

  /* Pager: < Page [n] of N >  1-500 of 2,500  Rows [500] */
  .tb #prevPage,
  .tb #nextPage { padding: 2px 9px; font-size: 17px; line-height: 1.15; }
  #pageJump {
    width: 3.4em;
    padding: 4px;
    border: 1px solid var(--fb-line);
    border-radius: 4px;
    background: var(--fb-surface);
    color: inherit;
    font-size: 13px;
    text-align: center;
    -moz-appearance: textfield;
  }
  #pageJump::-webkit-outer-spin-button,
  #pageJump::-webkit-inner-spin-button { -webkit-appearance: none; margin: 0; }
  #pageJump:focus { outline: none; border-color: var(--fb-accent); }
  #pageSize {
    margin-left: 4px;
    padding: 4px 6px;
    border: 1px solid var(--fb-line);
    border-radius: 4px;
    background: var(--fb-surface);
    color: inherit;
    font-size: 13px;
  }

  /* Pinned: --tb-top / --tb-h are the measured header and toolbar heights (set by the page) */
  .tb-sticky {
    position: sticky;
    top: var(--tb-top, var(--report-header-offset));
    z-index: 2500;
    margin: 0 0 6px 0;
    padding: 6px 2px;
    border-bottom: 1px solid var(--fb-line);
    background: #121212;
  }
  html[data-theme="light"] .tb-sticky { background: #fff; }

  /* Mark rows menu */
  .tb-menu { position: relative; }
  .tb-caret { margin-left: 4px; font-size: 10px; opacity: 0.7; }
  .tb .tb-menu-btn[aria-expanded="true"] { border-color: var(--fb-accent); }
  .tb-menu-panel {
    position: absolute;
    top: calc(100% + 4px);
    right: 0;
    z-index: 3100;
    display: flex;
    flex-direction: column;
    min-width: 240px;
    padding: 4px;
    border: 1px solid var(--fb-line);
    border-radius: 6px;
    background: var(--fb-panel);
    box-shadow: var(--fb-shadow);
  }
  .tb-menu-panel[hidden] { display: none; }
  .tb .tb-menu-panel button {
    width: 100%;
    padding: 6px 10px;
    border: none;
    border-radius: 3px;
    background: none;
    text-align: left;
    white-space: nowrap;
  }
  .tb .tb-menu-panel button:hover { background: var(--fb-hover); }
  .tb .tb-menu-panel button:disabled { background: none; }
  .tb-menu-note { max-width: 260px; padding: 6px 10px 4px; font-size: 11px; color: var(--fb-dim); }
  .tb-menu-sep { height: 1px; margin: 4px 0; background: var(--fb-line); }
  /* Export menu: format (segmented, same look as the Hosts export), then Copy / Download */
  .tb-export-panel { min-width: 270px; }
  .tb-export-formats { align-self: flex-start; margin: 4px 10px 2px; }

  /* Unescape is an on/off toggle */
  .tb #toggle-readable[aria-pressed="true"] { border-color: var(--fb-accent-strong); background: var(--fb-accent); color: #fff; }

  /* "Reset sort": a small link, only shown while the order is not the default */
  .tb button[hidden] { display: none; }
  .tb .tb-link { padding: 2px 6px; border: none; background: none; color: var(--fb-accent); font-size: 12px; }
  .tb .tb-link:hover { background: none; text-decoration: underline; }

  /* Pager below the table */
  .tb-bottom { justify-content: center; margin: 10px 0 24px; }

  /* Sort arrows in the table header (data-sort is set by the page); a dimmed arrow marks the
     column that sorts within the severity groups */
  #loot-table th[data-sort]::after { content: "\25B2"; margin-left: 4px; font-size: 10px; color: var(--fb-accent); }
  #loot-table th[data-sort="desc"]::after { content: "\25BC"; }
  #loot-table th.sort-secondary::after { opacity: 0.55; }
  html[data-theme="light"] #loot-table th[data-sort]::after { color: #fff; }
  #loot-table th[data-col="check"],
  #loot-table th[data-col="done"] { padding-left: 0; padding-right: 0; }

  /* Columns dropdown: one list in table order and a reset */
  .tb-cols-panel { min-width: 230px; }
  .tb-cols-list { display: flex; flex-direction: column; padding: 2px 4px; }
  .tb-cols-list .fb-item { padding: 3px 6px; }
  .tb-cols-list .fb-item:has(input:disabled) { cursor: default; }
  .tb-cols-list .fb-item:has(input:disabled) .fb-item-name { opacity: 0.6; }
  .tb-cols-hint { font-size: 12px; color: var(--fb-dim); } /* right after the symbol: "* flag" */

  .facet-count {
    font-size: 12px;
    font-variant-numeric: tabular-nums;
    white-space: nowrap;
    opacity: 0.8;
  }

  .facet-status {
    min-width: 11em;
    font-size: 12px;
    opacity: 0.75;
  }

  /* =========================
     Table layout
     ========================= */
  #loot-table {
    width: 100%;
    /* Narrower windows scroll the page sideways instead of squeezing the content column to nothing */
    min-width: 1200px;
    margin-top: 5px;
    table-layout: fixed;
    border-collapse: collapse;
    font-size: 14px;
  }

  /* Column widths (needs the <colgroup> classes). Short columns have fixed widths (550px in
     all); rule, keyword and UNC grow and shrink with the window (percent of the table width);
     content (no width) takes the rest: about 170px at 1200px, 260px at 1366px, 600px at 1920px. */
  #loot-table col.c-check { width: 32px; }
  #loot-table col.c-done { width: 32px; }
  #loot-table col.c-sev { width: 86px; }
  #loot-table col.c-actions { width: 140px; }
  #loot-table col.c-mod { width: 160px; }
  #loot-table col.c-ext { width: 100px; }
  #loot-table col.c-rule { width: 10%; }
  #loot-table col.c-key { width: 8%; }
  #loot-table col.c-unc { width: 21%; }
  /* c-content: no width => gets the rest */

  /* Default: no wrapping + ellipsis for compact columns */
  #loot-table td,
  #loot-table th {
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  #loot-table td {
    vertical-align: middle;
  }

  th {
    background: #282a36;
    color: #E0E0E0;
    font-size: 14px;
    font-weight: bold;
    padding: 8px;
    text-align: left;
    border: 1px solid #333;
    /* The line under the header is drawn inside the cell: with collapsed table borders a pinned
       header cell does not paint its own top/bottom borders, and rows showed through them */
    border-top: 0;
    border-bottom: 0;
    box-shadow: inset 0 -2px 0 #838383;
    position: sticky;
    cursor: pointer;
  }

  td {
    padding: 6px;
    border: 1px solid #333;
  }

  /* Center severity + actions columns */
  table td:nth-child(3),
  table td:nth-child(9) {
    text-align: center;
    vertical-align: middle;
  }

  tbody tr:nth-child(even) { background-color: #1A1A1A; }
  tbody tr:nth-child(odd) { background-color: #2A2A2A; }

  tbody tr:hover td:not(:nth-child(3)) {
    background-color: #444 !important;
  }

  /* Compact icon headers */
  #loot-table th[data-col="check"],
  #loot-table th[data-col="done"] {
    text-align: center;
    font-size: 16px;
    font-weight: 700;
    width: 32px;
  }

  /* Center first two checkbox columns */
  #loot-table td:nth-child(1),
  #loot-table td:nth-child(2) {
    text-align: center;
    vertical-align: middle;
    padding: 0;
  }

  #loot-table td:nth-child(1) input[type="checkbox"],
  #loot-table td:nth-child(2) input[type="checkbox"] {
    display: block;
    margin: 0 auto;
  }

  /* Allow wrapping only in UNC + content */
  #loot-table td:nth-child(7),   /* UNC */
  #loot-table td:nth-child(10) { /* content */
    white-space: normal;
    overflow: visible;
    text-overflow: clip;
    overflow-wrap: anywhere;
    word-break: break-word;
  }

  /* Actions column: allow tooltip to escape the cell */
  #loot-table td:nth-child(9),
  #loot-table th:nth-child(9) {
    overflow: visible !important;
  }

  #loot-table td:nth-child(9) {
    position: relative;
    z-index: 5;
  }

  /* =========================
     Column visibility toggles
     ========================= */
  #loot-table.hide-col-check th:nth-child(1),
  #loot-table.hide-col-check td:nth-child(1),
  #loot-table.hide-col-check col.c-check { display: none !important; }

  #loot-table.hide-col-done th:nth-child(2),
  #loot-table.hide-col-done td:nth-child(2),
  #loot-table.hide-col-done col.c-done { display: none !important; }

  #loot-table.hide-col-severity th:nth-child(3),
  #loot-table.hide-col-severity td:nth-child(3),
  #loot-table.hide-col-severity col.c-sev { display: none !important; }

  #loot-table.hide-col-rule th:nth-child(4),
  #loot-table.hide-col-rule td:nth-child(4),
  #loot-table.hide-col-rule col.c-rule { display: none !important; }

  #loot-table.hide-col-keyword th:nth-child(5),
  #loot-table.hide-col-keyword td:nth-child(5),
  #loot-table.hide-col-keyword col.c-key { display: none !important; }

  #loot-table.hide-col-modified th:nth-child(6),
  #loot-table.hide-col-modified td:nth-child(6),
  #loot-table.hide-col-modified col.c-mod { display: none !important; }

  #loot-table.hide-col-unc th:nth-child(7),
  #loot-table.hide-col-unc td:nth-child(7),
  #loot-table.hide-col-unc col.c-unc { display: none !important; }

  #loot-table.hide-col-extension th:nth-child(8),
  #loot-table.hide-col-extension td:nth-child(8),
  #loot-table.hide-col-extension col.c-ext { display: none !important; }

  #loot-table.hide-col-actions th:nth-child(9),
  #loot-table.hide-col-actions td:nth-child(9),
  #loot-table.hide-col-actions col.c-actions { display: none !important; }

  #loot-table.hide-col-content th:nth-child(10),
  #loot-table.hide-col-content td:nth-child(10),
  #loot-table.hide-col-content col.c-content { display: none !important; }


  /* =========================
    Column visibility toggles
    ========================= */
  html.readable-on #loot-table td:nth-child(10) {
    white-space: pre-wrap !important;   /* show \n and \t */
    overflow: visible !important;
    text-overflow: clip !important;
  }


  /* =========================
     Row actions (icons + tooltips)
     ========================= */
  .row-actions {
    position: relative;
    z-index: 6;
    display: flex;
    gap: 6px;
    align-items: center;
    justify-content: center;
  }

  .row-actions .act {
    position: relative; /* tooltip anchor */
    display: inline-flex;
    align-items: center;
    justify-content: center;
    width: 28px;
    height: 28px;
    padding: 0;
    border-radius: 6px;
    border: 1px solid rgba(255, 255, 255, 0.12);
    background: rgba(255, 255, 255, 0.03);
    color: inherit;
    cursor: pointer;
    text-decoration: none; /* for <a> */
  }

  .row-actions .act:hover {
    background: rgba(255, 255, 255, 0.08);
    transform: scale(1.06);
  }

  /* Ensure the icon inside open/save links fits nicely */
  .row-actions .act .icon {
    width: auto;
    height: auto;
    font-size: 18px;
    line-height: 1;
  }

  /* Fade actions slightly until hover (cleaner scanning) */
  #loot-body tr .row-actions { opacity: 0.75; }
  #loot-body tr:hover .row-actions { opacity: 1; }

  /* Copy feedback */
  .row-actions .act.copied {
    border-color: rgba(46, 204, 113, 0.55);
    background: rgba(46, 204, 113, 0.12);
  }

  .row-actions .act .tip {
    position: absolute;
    top: -26px;
    left: 50%;
    transform: translateX(-50%);
    font-size: 11px;
    padding: 3px 6px;
    border-radius: 6px;
    border: 1px solid rgba(255, 255, 255, 0.14);
    background: rgba(0, 0, 0, 0.85);
    color: inherit;
    white-space: nowrap;
    opacity: 0;
    pointer-events: none;
    transition: opacity 120ms ease;
  }

  .row-actions .act.show-tip .tip {
    opacity: 1;
  }

  /* =========================
     Row state styles (workflow)
     ========================= */
  /* Done: greyed out */
  #loot-body tr.done td {
    opacity: 0.55;
  }

  #loot-body tr.done td a,
  #loot-body tr.done td .icon {
    opacity: 0.7;
  }

  /* Flagged: subtle overlay on every cell except severity */
  #loot-body tr.flagged td:not(:nth-child(3)) {
    background-color: inherit;
    position: relative;
  }

  #loot-body tr.flagged td:not(:nth-child(3))::after {
    content: "";
    position: absolute;
    inset: 0;
    background: rgba(245, 197, 66, 0.10);
    pointer-events: none;
    z-index: 0;
  }

  #loot-body tr.flagged td:not(:nth-child(3)) > * {
    position: relative;
    z-index: 1;
  }

  /* =========================
     Modals
     ========================= */
  .modal-overlay {
    position: fixed;
    inset: 0;
    display: none;
    align-items: center;
    justify-content: center;
    padding: 20px;
    background: rgba(0, 0, 0, 0.65);
    z-index: 5000;
  }

  .modal-overlay.open {
    display: flex;
  }

  .modal {
    width: min(900px, 95vw);
    max-height: 85vh;
    overflow: auto;
    border-radius: 12px;
    border: 1px solid #333;
    background: #1E1E1E;
    color: inherit;
    box-shadow: 0 10px 30px rgba(0, 0, 0, 0.4);
  }

  .modal-header {
    position: sticky;
    top: 0;
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 12px 14px;
    border-bottom: 1px solid #333;
    background: rgba(30, 30, 30, 0.95);
  }

  .modal-title {
    font-weight: 700;
    font-size: 16px;
  }

  .modal-close { margin-left: auto; }
  .modal-body { padding: 12px 14px; }

  /* Job Info modal: labelled sections with key/value rows */
  :root {
    --ji-line: #343434;
    --ji-dim: rgba(224, 224, 224, 0.58);
    --ji-hover: #262626;
    --ji-sev-black: #e0e0e0;
  }
  html[data-theme="light"] {
    --ji-line: #d6d6d6;
    --ji-dim: rgba(0, 0, 0, 0.55);
    --ji-hover: #e9e9e9;
    --ji-sev-black: #111;
  }
  .modal.ji-modal { width: min(700px, 95vw); border-radius: 6px; }
  .ji-modal .modal-header { padding: 10px 14px; }
  .ji-modal .modal-title { font-size: 15px; }
  .ji-modal .modal-body { padding: 4px 16px 14px; }
  .ji-modal .modal-close { margin: 0 0 0 auto; padding: 6px 12px; border-radius: 4px; }
  .ji-modal button:hover,
  .ji-modal button:active { transform: none; }

  .ji-sec { padding: 12px 0 4px; }
  .ji-sec + .ji-sec { border-top: 1px solid var(--ji-line); }
  .ji-sec h3 {
    margin: 0 0 8px;
    font-size: 11px;
    font-weight: 700;
    letter-spacing: 0.07em;
    text-transform: uppercase;
    color: var(--ji-dim);
  }
  .ji-kv {
    display: grid;
    grid-template-columns: 120px minmax(0, 1fr);
    gap: 6px 14px;
    margin: 0;
    font-size: 13px;
  }
  .ji-kv dt { color: var(--ji-dim); }
  .ji-kv dd { margin: 0; min-width: 0; overflow-wrap: anywhere; }
  .ji-mono { font-family: Consolas, "Cascadia Mono", Menlo, monospace; font-size: 12.5px; }
  .ji-sub { font-size: 12px; color: var(--ji-dim); }

  .ji-modal .ji-copy {
    margin: 0 0 0 8px;
    padding: 1px 8px;
    border: 1px solid var(--ji-line);
    border-radius: 3px;
    background: none;
    color: rgb(106, 145, 230);
    font-size: 11px;
    vertical-align: 1px;
  }
  .ji-modal .ji-copy:hover { background: var(--ji-hover); }

  .ji-kv dd.ji-sevs { display: flex; flex-wrap: wrap; gap: 2px 14px; font-variant-numeric: tabular-nums; }
  .ji-s-black  { color: var(--ji-sev-black); }
  .ji-s-red    { color: #ff6b6b; }
  .ji-s-yellow { color: #f1c40f; }
  .ji-s-green  { color: #2ecc71; }
  html[data-theme="light"] .ji-s-red    { color: #d63031; }
  html[data-theme="light"] .ji-s-yellow { color: #b58f00; }
  html[data-theme="light"] .ji-s-green  { color: #1e8e4e; }

  /* Help window: shortcut list (key caps left, action right), mouse tips, about */
  .modal.help-modal { width: min(640px, 95vw); }
  .help-keys { display: grid; grid-template-columns: minmax(170px, max-content) minmax(0, 1fr); gap: 7px 16px; margin: 0; font-size: 13px; }
  .help-keys dt { white-space: nowrap; color: var(--ji-dim); }
  .help-keys dd { margin: 0; }
  .help-note { margin-left: 6px; font-weight: 400; letter-spacing: 0; text-transform: none; }
  .help-modal kbd {
    display: inline-block;
    min-width: 1.4em;
    padding: 1px 6px;
    border: 1px solid var(--fb-line);
    border-bottom-width: 2px;
    border-radius: 3px;
    background: var(--fb-surface);
    color: var(--fb-text, inherit);
    font: 12px/1.4 Consolas, "Cascadia Mono", Menlo, monospace;
    text-align: center;
  }
  .help-about { margin: 0 0 6px; font-size: 13px; }
  .help-keys + .help-about { margin-top: 10px; }
  .help-about a { color: rgb(106, 145, 230); }

  /* Hosts overview: sortable host table; hosts expand to their shares */
  /* Only the table scrolls (.hosts-scroll): the title row and the tools stay in place, so the
     table cannot scroll over them */
  .modal.hosts-modal { display: flex; flex-direction: column; width: min(1180px, 96vw); max-height: 88vh; overflow: hidden; border-radius: 6px; }
  .hosts-modal .modal-header { padding: 10px 14px; gap: 14px; }
  .hosts-modal .modal-title { font-size: 15px; }
  .hosts-modal .modal-body { display: flex; flex-direction: column; min-height: 0; padding: 10px 14px 14px; }
  .hosts-scroll { min-height: 0; overflow: auto; }
  .hosts-modal .modal-close { margin: 0; padding: 6px 12px; border-radius: 4px; }
  .hosts-modal button:hover,
  .hosts-modal button:active { transform: none; }
  .hosts-summary { font-size: 12px; color: var(--fb-dim); }
  .hosts-match { display: inline-flex; align-items: center; gap: 6px; margin-left: auto; font-size: 13px; white-space: nowrap; cursor: pointer; }
  .hosts-match input { margin: 0; }
  .hosts-tools { display: flex; align-items: center; gap: 8px; margin-bottom: 10px; }
  .hosts-grow { flex: 1; }
  #hosts-search {
    width: 260px;
    padding: 6px 9px;
    border: 1px solid var(--fb-line);
    border-radius: 4px;
    background: var(--fb-surface);
    color: inherit;
    font-size: 13px;
    outline: none;
  }
  #hosts-search:focus { border-color: var(--fb-accent); }
  .hosts-tools button {
    margin: 0;
    padding: 5px 10px;
    border: 1px solid var(--fb-line);
    border-radius: 4px;
    background: var(--fb-surface);
    color: inherit;
    font-size: 12px;
  }
  .hosts-tools button:hover { background: var(--fb-surface-hover); }

  /* Export menu (Hosts overview): content and format, then Copy / Download. Fixed position
     (top/right/max-height set on open), because the Hosts window clips overflow. */
  .hosts-export-panel { position: fixed; width: 460px; overflow: auto; }
  .hx-group { min-width: 0; margin: 0 0 10px; padding: 0; border: 0; }
  .hx-group legend {
    margin-bottom: 6px;
    padding: 0;
    color: var(--fb-dim);
    font-size: 11px;
    font-weight: 700;
    letter-spacing: 0.07em;
    text-transform: uppercase;
  }
  .hx-group > label {
    display: grid;
    grid-template-columns: auto 1fr; /* radio | name over hint */
    column-gap: 8px;
    padding: 4px 6px;
    border-radius: 4px;
    font-size: 13px;
    cursor: pointer;
  }
  .hx-group > label:hover { background: var(--fb-surface-hover); }
  .hx-group > label input { grid-row: span 2; margin: 2px 0 0; accent-color: var(--fb-accent); }
  .hx-group > label .fb-hint { grid-column: 2; }
  .hx-group > label .hx-filters { margin-top: 3px; color: var(--fb-accent); } /* the table's active filters */
  /* Format: segmented buttons (radios stay focusable: arrow keys switch) */
  .hx-formats { display: inline-flex; border: 1px solid var(--fb-line); border-radius: 4px; overflow: hidden; }
  .hx-formats label { position: relative; cursor: pointer; }
  .hx-formats input { position: absolute; opacity: 0; pointer-events: none; }
  .hx-formats span { display: block; padding: 5px 16px; font-size: 12px; font-weight: 600; }
  .hx-formats label + label span { border-left: 1px solid var(--fb-line); }
  .hx-formats label:hover span { background: var(--fb-surface-hover); }
  .hx-formats input:checked + span { background: var(--fb-accent); color: #fff; }
  .hx-formats input:focus-visible + span { outline: 2px solid var(--fb-accent); outline-offset: 2px; }
  .hx-info { margin: 0 0 10px; }
  .hx-actions { display: flex; justify-content: flex-end; gap: 8px; }
  .hosts-tools .hx-actions button { min-width: 96px; padding: 6px 12px; }
  .hosts-tools .hx-actions .hx-primary,
  .hosts-tools .hx-actions .hx-primary:hover { border-color: var(--fb-accent); background: var(--fb-accent); color: #fff; }

  .hosts-table { width: 100%; border-collapse: collapse; font-size: 13px; }
  .hosts-table th {
    position: sticky;
    top: 0; /* top of .hosts-scroll */
    z-index: 1;
    padding: 6px 8px;
    font-size: 12px;
    white-space: nowrap;
    user-select: none;
  }
  .hosts-table td { padding: 5px 8px; white-space: nowrap; font-variant-numeric: tabular-nums; }
  .hosts-table .h-num { text-align: right; }
  .hosts-table th.h-act-head { cursor: default; } /* Actions: not sortable */
  .hosts-table .h-arrow { margin-left: 3px; font-size: 10px; color: var(--fb-accent); }
  html[data-theme="light"] .hosts-table .h-arrow { color: #fff; }
  .hosts-table td.h-name { white-space: normal; overflow-wrap: anywhere; }
  .hosts-table td.h-name [data-toggle] { cursor: pointer; }
  .hosts-table td.h-sub { padding-left: 34px; }
  .hosts-table tr.h-share td { font-size: 12.5px; }
  .hosts-table tbody tr:hover td:nth-child(n) { background-color: var(--fb-hover) !important; }
  .h-dim { color: var(--fb-dim); font-weight: 400; }
  .h-0 { opacity: 0.35; }
  .h-zero { opacity: 0.55; }
  .h-mono { font-family: Consolas, "Cascadia Mono", Menlo, monospace; font-size: 12.5px; }
  .hosts-comment { font-size: 11px; color: var(--fb-dim); } /* share comment, e.g. "(Remote Admin)" */
  .hosts-table td.h-more { padding: 8px; text-align: center; white-space: normal; } /* "... and N more hosts" */
  .hosts-table .h-caret { width: 20px; margin: 0 6px 0 0; padding: 0; border: none; background: none; color: var(--fb-dim); font-size: 12px; }
  .hosts-table .h-caret:hover { background: none; color: inherit; }
  .hosts-table .h-ghost { visibility: hidden; } /* placeholder: Hide stays in place without Show only */
  .hosts-table .h-only,
  .hosts-table .h-ghost,
  .hosts-table .h-hide {
    margin: 0;
    padding: 2px 8px;
    border: 1px solid var(--fb-line);
    border-radius: 3px;
    background: none;
    color: var(--fb-accent);
    font-size: 11px;
  }
  .hosts-table .h-hide { margin-left: 4px; min-width: 56px; color: inherit; } /* same width as Unhide */
  .hosts-table .h-only:hover,
  .hosts-table .h-hide:hover { background: var(--fb-surface-hover); }
  /* Rows hidden in the table by the Share filter (Hide) */
  .hosts-table tr.h-hidden td.h-name > span[data-toggle],
  .hosts-table tr.h-hidden .h-mono { text-decoration: line-through; color: var(--fb-dim); }
  .hosts-table .h-tag {
    margin-left: 6px;
    padding: 0 5px;
    border: 1px solid var(--fb-line);
    border-radius: 3px;
    color: var(--fb-dim);
    font-size: 10.5px;
    white-space: nowrap;
  }
  /* Admin access (readable C$ / ADMIN$) and domain controllers */
  .hosts-table .h-badge {
    margin-left: 6px;
    padding: 0 5px;
    border: 1px solid transparent;
    border-radius: 3px;
    font-size: 10.5px;
    font-weight: 700;
    letter-spacing: 0.03em;
    white-space: nowrap;
  }
  .hosts-table .h-badge-admin { border-color: rgba(255, 152, 0, 0.6); background: rgba(255, 152, 0, 0.16); color: #ffb74d; }
  .hosts-table .h-badge-dcadmin { border-color: #d32f2f; background: #d32f2f; color: #fff; }
  .hosts-table .h-badge-dc,
  .hosts-table .h-badge-role { border-color: var(--fb-line); color: var(--fb-dim); } /* DC without admin, server roles */
  .hosts-table .h-badge-role { margin-left: 4px; }
  .hosts-table .h-badge-share { border-color: rgba(255, 152, 0, 0.45); color: #ffb74d; font-weight: 600; }
  html[data-theme="light"] .hosts-table .h-badge-admin,
  html[data-theme="light"] .hosts-table .h-badge-share { color: #a85a00; }
  .hosts-check { display: inline-flex; align-items: center; gap: 6px; font-size: 13px; white-space: nowrap; cursor: pointer; }
  .hosts-check input { margin: 0; }
  .hosts-check:has(input:disabled) { opacity: 0.5; cursor: default; }

  /* Search highlights */
  mark.hit {
    padding: 0 2px;
    border-radius: 3px;
    background: rgba(255, 235, 59, 0.25);
    color: inherit;
  }

  /* =========================
     Light theme overrides
     ========================= */
  html[data-theme="light"] body {
    background: #ffffff;
    color: #111;
  }

  html[data-theme="light"] h1,
  html[data-theme="light"] h2 {
    color: #000099;
  }

  html[data-theme="light"] table {
    background: #fff;
    color: #111;
  }

  html[data-theme="light"] th {
    background: linear-gradient(#49708f, #293f50);
    color: #fff;
    border: 1px solid #ccc;
    border-top: 0;
    border-bottom: 0;
    box-shadow: inset 0 -2px 0 #ccc;
  }

  html[data-theme="light"] td {
    border: 1px solid #ddd;
  }

  html[data-theme="light"] tbody tr:nth-child(even) { background: #f0f0f2; }
  html[data-theme="light"] tbody tr:nth-child(odd) { background: #ffffff; }

  html[data-theme="light"] tbody tr:hover td:not(:nth-child(3)) {
    background-color: lightblue !important;
  }

  html[data-theme="light"] #report-header {
    background: rgba(255, 255, 255, 0.92);
    border-bottom: 1px solid #ccc;
  }

  html[data-theme="light"] #filter-menu { border: 1px solid #ccc; }


  html[data-theme="light"] .hdr-sub .sev.black {
    color: #111;
  }

  html[data-theme="light"] mark.hit {
    background: rgba(255, 235, 59, 0.55);
  }

  html[data-theme="light"] .modal {
    background: #fff;
    border: 1px solid #ccc;
  }

  html[data-theme="light"] .modal-header {
    background: rgba(255, 255, 255, 0.95);
    border-bottom: 1px solid #ccc;
  }
</style>

"@


# ---------------- HTML skeleton (NO huge table) ----------------
$safeInputName = [System.Net.WebUtility]::HtmlEncode([string]$baseInfo.Snaffler_File)
$titleAndTable = @"
<div id="report-header">
  <div class="hdr-left">
    <span id="report-sha256" style="display:none;">$($baseInfo.SHA256)</span>
    <div class="hdr-title">
      <span class="hdr-name">SnafflerParser Loot Report</span>
    </div>
    <div class="hdr-sub">
      <span class="hdr-meta">Input: <strong>$safeInputName</strong></span>
      <span class="hdr-dot">&#8226;</span>
      <span class="hdr-meta">Files: <strong id="hdr-files">$filesum</strong></span>
      <span class="hdr-dot">&#8226;</span>
      <span class="hdr-meta sev black">B: <strong id="hdr-count-black">$blackscount</strong></span>
      <span class="hdr-meta sev red">R: <strong id="hdr-count-red">$redscount</strong></span>
      <span class="hdr-meta sev yellow">Y: <strong id="hdr-count-yellow">$yellowscount</strong></span>
      <span class="hdr-meta sev green">G: <strong id="hdr-count-green">$greenscount</strong></span>
      <span class="hdr-dot">&#8226;</span>
      <span class="hdr-meta">
        <button type="button" id="hdr-reviewed" class="hdr-chip">Reviewed <strong id="hdr-reviewed-count">0</strong></button>
        <span class="hdr-dot">&#183;</span>
        <button type="button" id="hdr-flagged" class="hdr-chip">Flagged <strong id="hdr-flagged-count">0</strong></button>
      </span>
      <span class="hdr-dot">&#8226;</span>
      <span class="hdr-meta">Parsed: <strong>$(Format-TimePrettyUtc $baseInfo.Report_GeneratedUtc)</strong></span>

    </div>
  </div>

  <div class="hdr-right">
    <button id="show-hosts" type="button" title="Hosts with their shares, findings and review progress">Hosts</button>
    <button id="show-input-info" type="button">Job Info</button>
    <div class="tb-menu hdr-menu">
      <button id="progress-menu" type="button" class="tb-menu-btn" aria-haspopup="true" aria-expanded="false" title="Back up, move, restore or reset your flags and reviewed marks">Progress<span class="tb-caret">&#9662;</span></button>
      <div class="tb-menu-panel" hidden>
        <div class="tb-menu-note">Your &#9733; and &#10003; marks are saved in this browser only (localStorage). Export them as a file to keep a backup or to continue on another computer.</div>
        <div class="tb-menu-sep"></div>
        <button id="export-progress" type="button" title="Download flags and reviewed marks for every finding in this report, including hidden rows">Export progress (download JSON)</button>
        <button id="import-progress" type="button" title="Restore marks from a progress file for this Snaffler input; replaces marks for covered findings">Import progress from file&#8230;</button>
        <div class="tb-menu-sep"></div>
        <button id="reset-progress" type="button" class="hdr-danger" title="Delete all flags and reviewed marks of this report (asks first)">Reset marks&#8230;</button>
      </div>
    </div>
    <input id="progress-file" type="file" accept=".json,application/json" aria-label="Progress JSON file" hidden>
    <button id="theme-toggle" type="button" title="Toggle theme">Light mode</button>
    <button id="show-help" type="button" title="Keyboard shortcuts and about (?)" aria-label="Help">?</button>
  </div>
</div>

<div id="progress-feedback" class="progress-feedback" role="status" aria-live="polite" hidden></div>
<div id="browser-save-warning" class="progress-feedback" role="status" aria-live="polite" hidden></div>

<div id="filter-menu"></div>

<div id="pager" class="tb tb-sticky">
  <div class="tb-group tb-pager">
    <button id="prevPage" type="button" title="Previous page" aria-label="Previous page">&#8249;</button>
    <span class="tb-label">Page</span>
    <input id="pageJump" type="number" min="1" step="1" aria-label="Page" title="Type a page number and press Enter">
    <span class="tb-label" id="pageTotal">of 1</span>
    <button id="nextPage" type="button" title="Next page" aria-label="Next page">&#8250;</button>
    <span class="tb-range" id="pageRange"></span>
    <label class="tb-label">Rows
      <select id="pageSize">
        <option>100</option>
        <option>250</option>
        <option selected>500</option>
        <option>1000</option>
        <option>5000</option>
      </select>
    </label>
    <button id="resetSort" type="button" class="tb-link" title="Back to the default order: severity (Black first), then newest modified first" hidden>Reset sort</button>
  </div>
  <span class="tb-grow"></span>
  <div class="tb-menu">
    <button type="button" class="tb-menu-btn" aria-haspopup="true" aria-expanded="false"><span id="bulk-menu-label">Mark rows</span><span class="tb-caret">&#9662;</span></button>
    <div class="tb-menu-panel" role="menu" hidden>
      <div id="bulk-count" class="tb-menu-note"></div>
      <button id="bulk-flag" type="button" role="menuitem">&#9733; Flag all</button>
      <button id="bulk-done" type="button" role="menuitem">&#10003; Mark all as reviewed</button>
      <button id="bulk-clear" type="button" role="menuitem">Clear flags and reviewed marks</button>
      <div class="tb-menu-sep"></div>
      <button id="bulk-undo" type="button" role="menuitem" disabled>Undo</button>
    </div>
  </div>
  <div class="tb-menu">
    <button id="cols-btn" type="button" class="tb-menu-btn" aria-haspopup="true" aria-expanded="false" title="Choose visible columns">Columns<span class="tb-caret">&#9662;</span></button>
    <div class="tb-menu-panel tb-cols-panel" hidden>
      <div class="tb-menu-note">Visible columns (applied at once)</div>
      <div id="cols-list" class="tb-cols-list"></div>
      <div class="tb-menu-sep"></div>
      <button id="cols-reset" type="button" data-keep-open>Reset to default (all columns)</button>
    </div>
  </div>
  <button id="toggle-readable" type="button" aria-pressed="false" title="Show content with escape sequences decoded (experimental)">Unescape</button>
  <div class="tb-menu">
    <button id="table-export-btn" type="button" class="tb-menu-btn" aria-haspopup="true" aria-expanded="false" title="Copy or download the rows matching the current filters (CSV, TSV, JSON, TXT)">Export<span class="tb-caret">&#9662;</span></button>
    <div id="table-export-panel" class="tb-menu-panel tb-export-panel" hidden>
      <div id="table-export-note" class="tb-menu-note"></div>
      <div class="tb-export-formats hx-formats" role="radiogroup" aria-label="Format">
        <label><input type="radio" name="tx-format" value="csv" checked><span>CSV</span></label>
        <label><input type="radio" name="tx-format" value="tsv"><span>TSV</span></label>
        <label><input type="radio" name="tx-format" value="json"><span>JSON</span></label>
        <label><input type="radio" name="tx-format" value="txt"><span>TXT</span></label>
      </div>
      <div id="table-export-hint" class="tb-menu-note"></div>
      <div class="tb-menu-sep"></div>
      <button type="button" data-table-export="copy" data-keep-open>Copy to clipboard</button>
      <button type="button" data-table-export="download">Download file</button>
    </div>
  </div>
</div>




<table id="loot-table">
  <colgroup>
    <col class="c-check">
    <col class="c-done">
    <col class="c-sev">
    <col class="c-rule">
    <col class="c-key">
    <col class="c-mod">
    <col class="c-unc">
    <col class="c-ext">
    <col class="c-actions">
    <col class="c-content">
  </colgroup>
  <thead>
    <tr>
      <th data-col="check" title="Flag">&#9733;</th>
      <th data-col="done" title="Reviewed">&#10003;</th>
      <th data-col="severity">severity</th>
      <th data-col="rule">rule</th>
      <th data-col="keyword">keyword</th>
      <th data-col="modified">modified</th>
      <th data-col="unc">unc</th>
      <th data-col="extension">extension</th>
      <th data-col="actions">actions</th>
      <th data-col="content">content</th>
    </tr>
  </thead>
  <tbody id="loot-body"></tbody>
</table>

<div id="pager-bottom" class="tb tb-bottom" hidden>
  <button id="prevPageBottom" type="button">&#8249; Previous</button>
  <span id="pageInfoBottom" class="tb-label"></span>
  <button id="nextPageBottom" type="button">Next &#8250;</button>
</div>
"@


# ---------------- Build JSON blob from the PS objects ----------------
# The page treats a missing check/done as unchecked, so the objects are serialized as-is.
# -InputObject @(...) keeps a JSON array even for a single finding (the page needs an array).
$json = ConvertTo-Json -InputObject @($object) -Depth 6 -Compress
$json = $json -replace '</script', '<\/script'
$dataBlob = "<script id='loot-data' type='application/json'>$json</script>"

# Share list for the Hosts overview: every readable share from the [Share] lines (so hosts and
# shares without findings show up too), with its comment if the log has one
$shareList = @(foreach ($shareUnc in $sharesSet) {
  [pscustomobject]@{ unc = $shareUnc; comment = $(if ($shareComments.ContainsKey($shareUnc)) { $shareComments[$shareUnc] } else { '' }) }
})
$shareJson = (ConvertTo-Json -InputObject $shareList -Compress) -replace '</', '<\/'
$shareBlob = "<script id='share-data' type='application/json'>$shareJson</script>"

# ---------------- Compose & write final HTML ----------------

# ---- Parse Snaffler Finished + Duration into objects (so we can pretty print consistently) ----
$finishedObj = $null
if ($baseInfo.Snaffler_EndTime) {
  try {
    # "21/01/2025 07:30:59" (assumed local machine time)
    $finishedObj = [DateTime]::ParseExact(
      $baseInfo.Snaffler_EndTime,
      'dd/MM/yyyy HH:mm:ss',
      [System.Globalization.CultureInfo]::InvariantCulture
    )
  } catch {
    $finishedObj = $baseInfo.Snaffler_EndTime # fallback string
  }
}

$durationObj = $null
if ($baseInfo.Snaffler_Duration) {
  try { $durationObj = [TimeSpan]::Parse($baseInfo.Snaffler_Duration) } catch { $durationObj = $null }
}

# ---- Job Info modal: Snaffler run / Input file / Report ----
function ConvertTo-HtmlText([object]$Value) { [System.Net.WebUtility]::HtmlEncode([string]$Value) }

$jiAccount  = if ($baseInfo.Snaffler_User) { "$($baseInfo.Snaffler_Domain)\$($baseInfo.Snaffler_User)" } else { '-' }
$jiHost     = if ($baseInfo.Snaffler_Host) { $baseInfo.Snaffler_Host } else { '-' }
$jiStarted  = if ($baseInfo.Snaffler_StartTime) { Format-TimePrettyUtc $baseInfo.Snaffler_StartTime } else { '-' }
$jiFinished = if ($null -ne $finishedObj) { ConvertTo-HtmlText (Format-TimePrettyUtc $finishedObj) }
              else { '- <span class="ji-sub">(not in the log: the job was stopped or is still running)</span>' }
$jiDuration = if ($null -ne $durationObj) { Format-DurationPretty $durationObj } else { '-' }
$jiParser   = if ($baseInfo.Parser_Duration.TotalSeconds -lt 1) { '<1s' } else { Format-DurationPretty $baseInfo.Parser_Duration }
$jiShares   = "<span data-num=""$($baseInfo.Share_Count)"">$($baseInfo.Share_Count)</span>"
if ($baseInfo.Share_Count -gt 0) {
  $jiShares += " on <span data-num=""$($baseInfo.Share_HostCount)"">$($baseInfo.Share_HostCount)</span> host$(if ($baseInfo.Share_HostCount -ne 1) { 's' })"
}

# Finding counts are filled in by the page from this report's data (like the header numbers)
$inputInfo = @"
<div id="input-info-modal" class="modal-overlay" aria-hidden="true">
  <div class="modal ji-modal" role="dialog" aria-labelledby="ji-title">
    <div class="modal-header">
      <div class="modal-title" id="ji-title">Job Info</div>
      <button id="modal-close" class="modal-close" type="button">Close</button>
    </div>
    <div class="modal-body">
      <section class="ji-sec">
        <h3>Snaffler run</h3>
        <dl class="ji-kv">
          <dt>Account</dt><dd class="ji-mono">$(ConvertTo-HtmlText $jiAccount)</dd>
          <dt>Host</dt><dd class="ji-mono">$(ConvertTo-HtmlText $jiHost)</dd>
          <dt>Started</dt><dd>$(ConvertTo-HtmlText $jiStarted)</dd>
          <dt>Finished</dt><dd>$jiFinished</dd>
          <dt>Duration</dt><dd>$(ConvertTo-HtmlText $jiDuration)</dd>
          <dt>Log errors</dt><dd><span data-num="$($baseInfo.Snaffler_ErrorLines)">$($baseInfo.Snaffler_ErrorLines)</span> <span class="ji-sub">[Error] lines in the Snaffler log</span></dd>
        </dl>
      </section>
      <section class="ji-sec">
        <h3>Input file</h3>
        <dl class="ji-kv">
          <dt>File</dt><dd>$safeInputName <span class="ji-sub">($(ConvertTo-HtmlText (Format-FileSize $baseInfo.Input_Size)))</span></dd>
          <dt>SHA256</dt><dd><span class="ji-mono" id="ji-sha256">$(ConvertTo-HtmlText $baseInfo.SHA256)</span><button type="button" class="ji-copy" id="ji-copy-sha" title="Copy SHA256">Copy</button></dd>
        </dl>
      </section>
      <section class="ji-sec">
        <h3>Report</h3>
        <dl class="ji-kv">
          <dt>Findings</dt><dd><strong id="ji-findings">$filesum</strong></dd>
          <dt>Severity</dt><dd class="ji-sevs">
            <span class="ji-s-black">Black <span id="ji-count-black">$blackscount</span></span>
            <span class="ji-s-red">Red <span id="ji-count-red">$redscount</span></span>
            <span class="ji-s-yellow">Yellow <span id="ji-count-yellow">$yellowscount</span></span>
            <span class="ji-s-green">Green <span id="ji-count-green">$greenscount</span></span>
          </dd>
          <dt>Shares</dt><dd>$jiShares</dd>
          <dt>Admin access</dt><dd><span id="ji-admin">-</span> <span class="ji-sub">hosts with a readable C`$ or ADMIN`$ (marked in the Hosts window)</span></dd>
          <dt>Server roles</dt><dd><span id="ji-roles">-</span> <span class="ji-sub">from well-known share names</span></dd>
          <dt>Generated</dt><dd>$(ConvertTo-HtmlText (Format-TimePrettyUtc $baseInfo.Report_GeneratedUtc)) <span class="ji-sub">(parser $(ConvertTo-HtmlText $jiParser))</span></dd>
        </dl>
      </section>
    </div>
  </div>
</div>
"@


# Put inputInfo + skeleton table + json blob into body
# Hosts overview (filled by the page from the findings and the share list)
$hostsModal = @'
<div id="hosts-modal" class="modal-overlay" aria-hidden="true">
  <div class="modal hosts-modal" role="dialog" aria-labelledby="hosts-title">
    <div class="modal-header">
      <div class="modal-title" id="hosts-title">Hosts</div>
      <span class="hosts-summary" id="hosts-summary"></span>
      <label class="hosts-match" title="Count only the findings that match the table's filters and search (Export then leaves out hosts and shares without matching findings)"><input type="checkbox" id="hosts-match"> Match current filters</label>
      <button id="hosts-close" class="modal-close" type="button">Close</button>
    </div>
    <div class="modal-body">
      <div class="hosts-tools">
        <input id="hosts-search" type="text" placeholder="Filter hosts or shares&#8230; (e.g. fs01)" autocomplete="off" spellcheck="false">
        <label class="hosts-check"><input type="checkbox" id="hosts-admin"> Admin hosts only</label>
        <button id="hosts-expand" type="button" title="Show or hide the shares of every listed host">Expand all</button>
        <span class="hosts-grow"></span>
        <div class="hosts-export" id="hosts-export">
          <button id="hosts-export-btn" type="button" aria-haspopup="dialog" aria-expanded="false" aria-controls="hosts-export-panel" title="Copy or download the hosts listed below (hosts, shares, counts; CSV, TSV, JSON, TXT)">Export <span class="fb-caret">&#9662;</span></button>
          <div id="hosts-export-panel" class="fb-panel fb-right hosts-export-panel" role="dialog" aria-label="Export the listed hosts" hidden>
            <fieldset class="hx-group">
              <legend>Content</legend>
              <label><input type="radio" name="hx-content" value="hosts"> <b>Hosts</b> <span class="fb-hint">Host names</span></label>
              <label><input type="radio" name="hx-content" value="shares"> <b>Shares</b> <span class="fb-hint">UNC paths (\\host\share)</span></label>
              <label><input type="radio" name="hx-content" value="hostCounts" checked> <b>Hosts + counts</b> <span class="fb-hint">One row per host: shares, findings per severity, reviewed / flagged</span></label>
              <label><input type="radio" name="hx-content" value="shareCounts"> <b>Hosts + shares + counts</b> <span class="fb-hint">One row per share with its host (JSON: hosts with their shares nested)</span></label>
            </fieldset>
            <fieldset class="hx-group">
              <legend>Filters</legend>
              <label><input type="checkbox" id="hx-match"> <b>Respect the table's filters</b> <span class="fb-hint">Only hosts and shares with matching findings, counted from those (same as <i>Match current filters</i>)</span> <span class="fb-hint hx-filters" id="hx-filters"></span></label>
            </fieldset>
            <fieldset class="hx-group">
              <legend>Format</legend>
              <div class="hx-formats">
                <label><input type="radio" name="hx-format" value="csv" checked><span>CSV</span></label>
                <label><input type="radio" name="hx-format" value="tsv"><span>TSV</span></label>
                <label><input type="radio" name="hx-format" value="json"><span>JSON</span></label>
                <label><input type="radio" name="hx-format" value="txt"><span>TXT</span></label>
              </div>
            </fieldset>
            <div class="hx-info fb-hint" id="hosts-export-info" aria-live="polite"></div>
            <div class="hx-actions">
              <button type="button" data-export="copy">Copy</button>
              <button type="button" data-export="download" class="hx-primary">Download</button>
            </div>
          </div>
        </div>
      </div>
      <div class="hosts-scroll"><table class="hosts-table" id="hosts-table"><thead></thead><tbody></tbody></table></div>
    </div>
  </div>
</div>
'@

# Help ("?" button or the ? key): shortcuts, mouse tips, about
$helpModal = @'
<div id="help-modal" class="modal-overlay" aria-hidden="true">
  <div class="modal ji-modal help-modal" role="dialog" aria-labelledby="help-title">
    <div class="modal-header">
      <div class="modal-title" id="help-title">Help</div>
      <button id="help-close" class="modal-close" type="button">Close</button>
    </div>
    <div class="modal-body">
      <section class="ji-sec">
        <h3>Review rows <span class="help-note">click a &#9733; or &#10003; box in a row first</span></h3>
        <dl class="help-keys">
          <dt><kbd>&#8593;</kbd> <kbd>&#8595;</kbd> or <kbd>W</kbd> <kbd>S</kbd></dt><dd>Move to the row above / below</dd>
          <dt><kbd>&#8592;</kbd> <kbd>&#8594;</kbd> or <kbd>A</kbd> <kbd>D</kbd></dt><dd>Switch between &#9733; (flag) and &#10003; (reviewed)</dd>
          <dt><kbd>Space</kbd></dt><dd>Tick or untick the focused box</dd>
          <dt><kbd>1</kbd> / <kbd>2</kbd></dt><dd>Toggle &#9733; / &#10003; of the focused row</dd>
        </dl>
        <p class="help-about ji-sub">Review marks are saved automatically in this browser. In the <em>Progress</em> menu, <em>Export progress</em> downloads a JSON backup for every finding in this report, including hidden rows. <em>Import progress</em> restores the saved states, including cleared boxes, for covered findings; other findings keep their marks. Progress transfers between full, split and re-sorted reports of the exact same Snaffler input (matching SHA256).</p>
      </section>
      <section class="ji-sec">
        <h3>Mouse</h3>
        <dl class="help-keys">
          <dt><kbd>Ctrl</kbd> / <kbd>Alt</kbd> + click</dt><dd>In the filters: show only that severity, year, extension or share</dd>
          <dt>Column header</dt><dd>Sort by that column; click again to reverse (<em>Reset sort</em> in the toolbar goes back)</dd>
          <dt>Filter tag</dt><dd>Click a tag below the filter bar to remove that filter</dd>
          <dt>Reviewed / Flagged</dt><dd>The counters in the header hide reviewed rows / show only flagged rows</dd>
        </dl>
      </section>
      <section class="ji-sec">
        <h3>About</h3>
        <p class="help-about">SnafflerParser Repo: <a href="https://github.com/zh54321/snaffler_parser" target="_blank" rel="noopener">github.com/zh54321/snaffler_parser &#8599;</a></p>
      </section>
    </div>
  </div>
</div>
'@

$body = "$inputInfo $hostsModal $helpModal $titleAndTable $dataBlob $shareBlob"

$htmlOutput = ConvertTo-Html -Head $css,$Header -Body $body

$htmlOutput | Out-File -LiteralPath "$($outputname)_loot_$($name).html" -Encoding UTF8
Add-ReportFile "$($outputname)_loot_$($name).html" 'HTML'

}


# Script section-----------------------------------------------------------------------------------

$asciiBanner = @"
 ____               __  __ _             ____                          
/ ___| _ __   __ _ / _|/ _| | ___ _ __  |  _ \ __ _ _ __ ___  ___ _ __ 
\___ \|  _ \ / _  | |_| |_| |/ _ \ '__| | |_) / _  | '__/ __|/ _ \ '__|
 ___) | | | | (_| |  _|  _| |  __/ |    |  __/ (_| | |  \__ \  __/ |   
|____/|_| |_|\__,_|_| |_| |_|\___|_|    |_|   \__,_|_|  |___/\___|_|   

"@

if ($Help) {
	get-help $MyInvocation.MyCommand.Definition -full
	return
}

$script:reportFiles = [System.Collections.Generic.List[object]]::new()
$script:reportsListed = $false
$script:activeCliStage = $null
$ErrorActionPreference = 'Stop'

try {
Write-Host $asciiBanner -ForegroundColor Cyan

$parserStart = [DateTimeOffset]::UtcNow

# Resolve the input path once; every input lookup uses the literal path.
$inPath = if ([System.IO.Path]::IsPathRooted($InputPath)) { $InputPath } else { Join-Path -Path $PWD.Path -ChildPath $InputPath }
$inPath = [System.IO.Path]::GetFullPath($inPath)

if ($RunSnaffler) {
	Write-Host '[Snaffler] Running Snaffler ...'
	.\Snaffler.exe -o $inPath -s -y
	if ($LASTEXITCODE -ne 0) { throw "Snaffler failed with exit code $LASTEXITCODE." }
}

# Check if gridviewfile should be loaded
if ($LoadGridView) {
	gridview load
	Write-Host ''
	Write-Host 'Completed successfully.' -ForegroundColor Green
	return
}

# Check snaffler input file and load it
Write-Host "  Input   $inPath"
if (!(Test-Path -LiteralPath $inpath -PathType Leaf)) {
	throw "Input file not found: $inPath"
} else {
	$inputFile = Get-Item -LiteralPath $inPath
	Write-Host "  Size    $(Format-FileSize $inputFile.Length)"
	Write-Host ''

	if ($inputFile.Length -ge 300) {
		Start-CliStage '1/3' 'Parsing findings and shares'
		$outputname = $inputFile.BaseName

		# Share container (findings are collected by the parse loop below)
		$sharesSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
		# Share comment per UNC (e.g. "Remote Admin"), only if the [Share] lines carry one
		$shareComments = [System.Collections.Generic.Dictionary[string,string]]::new([System.StringComparer]::OrdinalIgnoreCase)


		$baseInfo = [PsCustomObject]@{
			Snaffler_File = Split-Path $inpath -Leaf
			SHA256 = $(Get-FileHash -LiteralPath $inpath).Hash
      Snaffler_EndTime    = $null
      Snaffler_Duration   = $null
		}

		$firstLine = Get-Content -LiteralPath $inpath -TotalCount 1

		# Every line starts with "[DOMAIN\user@HOST]<tab>timestamp": the account Snaffler ran as
		# (DOMAIN is the computer name for local accounts) and the computer it ran on
		$pattern = '\[(?<domain>[^\\\]]*)\\(?<user>[^@\]]*)@(?<host>[^\]]*)\]\s+(?<timestamp>\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}Z)'


		if ($firstLine -match $pattern) {
			$baseInfo | Add-Member -NotePropertyName Snaffler_Domain -NotePropertyValue $matches['domain']
			$baseInfo | Add-Member -NotePropertyName Snaffler_User -NotePropertyValue $matches['user']
			$baseInfo | Add-Member -NotePropertyName Snaffler_Host -NotePropertyValue $matches['host']
			$baseInfo | Add-Member -NotePropertyName Snaffler_StartTime -NotePropertyValue $matches['timestamp']
		}

	} else {
		throw 'Input file is smaller than 300 bytes. Check that it contains Snaffler TSV output (-y).'
	}

}


# We already read first line for baseInfo, now stream everything.
# The per-line work uses PowerShell operators (-split, -match, ...) rather than .NET method
# calls (ReadLine, Split, GetExtension, List.Add, ...): on PowerShell 7 every method call
# made from script is expensive (~20 us measured), which made this loop ~4x slower.
# Each [File] line becomes one object; the loop's output is collected into $files.
$findingId = 0
$errorLines = 0
$files = @(foreach ($raw in [System.IO.File]::ReadLines($inPath)) {

        # Split on tab; keep empties (important because the snaffler output file has blank columns)
        $cols = $raw -split "`t"

        # Need at least 3 columns for Type check: [0]=user, [1]=timestamp, [2]=typ
        # (also skips blank lines)
        if ($cols.Length -lt 3) { continue }

        $typ = $cols[2]

        if ($typ -eq "[File]") {
            # A [File] line is tab-separated. Columns by index:
            #   cols[0]  user@host
            #   cols[1]  timestamp
            #   cols[2]  [File]
            #   cols[3]  severity (Black/Red/Yellow/Green)
            #   cols[4]  rule name
            #   cols[5]  readable  (R or empty)
            #   cols[6]  writable  (W or empty)
            #   cols[7]  modifiable (M or empty)
            #   cols[8]  matched keyword/string
            #   cols[9]  file size (bytes)
            #   cols[10] last-modified timestamp
            #   cols[11] UNC path
            #
            # Snaffler added a new column after the UNC in release 1.0.244:
            #   OLD (13 cols): cols[12] = content (matched text snippet)
            #   NEW (14 cols): cols[12] = original filename (for SCCM content-lib files; usually empty)
            #                  cols[13] = content
            if ($cols.Length -lt 12) { continue }

            $unc = $cols[11]
            if ($unc -notmatch '\S') { continue }

            # Stable finding number (1 = first finding in the input). It is the same in the full,
            # split and re-sorted reports of this input, so the HTML report stores marks by it.
            $findingId++

            # Properties in export column order, so all exports can use these objects directly
            [PsCustomObject]@{
                severity  = $cols[3]
                rule      = $cols[4]
                keyword   = $cols[8]
                modified  = $cols[10]
                # Same result as [IO.Path]::GetExtension: last ".xyz" after the last path separator
                extension = if ($unc -match '(\.[^.\\/]+)$') { $Matches[1] } else { '' }
                unc       = $unc
                # Support both old (13-col) and new (14-col) Snaffler output formats.
                content   = if ($cols.Length -gt 13) { $cols[13] } elseif ($cols.Length -gt 12) { $cols[12] } else { '' }
                id        = $findingId
            }
            continue
        }

        # ---- Job end/duration info (cheap: only runs for [Info] lines) ----
        if ($typ -eq "[Info]" -and $cols.Length -ge 4) {
            $msg = $cols[3]

            # Example: "Finished at 21/01/2025 07:30:59"
            if ($msg -like "Finished at*") {
                if ($msg -match '^Finished at\s+(?<dt>\d{1,2}/\d{1,2}/\d{4}\s+\d{2}:\d{2}:\d{2})') {
                    $baseInfo.Snaffler_EndTime = $Matches.dt
                } else {
                    # fallback: store full message if format differs
                    $baseInfo.Snaffler_EndTime = $msg
                }
                continue
            }

            # Example: "Snafflin' took 00:05:00.0467798"
            if ($msg -like "Snafflin'*took*") {
                if ($msg -match "took\s+(?<dur>\d{2}:\d{2}:\d{2}(?:\.\d+)?)") {
                    $baseInfo.Snaffler_Duration = $Matches.dur
                } else {
                    $baseInfo.Snaffler_Duration = $msg
                }
                continue
            }

        }


        if ($typ -eq "[Share]") {
            # Columns (0-based): user, time, typ, color, unc, rights[, share comment if the log has one]
            if ($cols.Length -gt 4) {
                $shareUnc = $cols[4]
                if ($shareUnc -match '\S') {
                    [void]$sharesSet.Add($shareUnc)
                    if ($cols.Length -gt 6 -and $cols[6] -match '\S' -and -not $shareComments.ContainsKey($shareUnc)) {
                        $shareComments[$shareUnc] = $cols[6].Trim()
                    }
                }
            }
            continue
        }

        # Counted for the Job Info modal (e.g. "Failure parsing \\host\share\key.pem")
        if ($typ -eq "[Error]") { $errorLines++ }
})

# Job Info: log errors, input size, shares and the hosts they are on (\\host\share)
$shareHosts = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($shareUnc in $sharesSet) {
    if ($shareUnc -match '^\\\\([^\\]+)\\') { [void]$shareHosts.Add($Matches[1]) }
}
$baseInfo | Add-Member -NotePropertyName Snaffler_ErrorLines -NotePropertyValue $errorLines
$baseInfo | Add-Member -NotePropertyName Input_Size -NotePropertyValue $inputFile.Length
$baseInfo | Add-Member -NotePropertyName Share_Count -NotePropertyValue $sharesSet.Count
$baseInfo | Add-Member -NotePropertyName Share_HostCount -NotePropertyValue $shareHosts.Count

$shares = $sharesSet |
    ForEach-Object { [PsCustomObject]@{ unc = $_ } } |
    Sort-Object -Property unc



# The share list is written together with the reports in stage 3.
$shareCount = $sharesSet.Count
Complete-CliStage

$sortLabel = switch ($SortBy) {
    'modified' { 'modified date' }
    'unc'      { 'UNC path' }
    default    { $SortBy }
}
Start-CliStage '2/3' "Sorting by severity, then $sortLabel"

# Findings of one severity, sorted by the -SortBy column (descending only for modified).
# Filtering with foreach and sorting each group by property name is much faster than one
# Sort-Object with script blocks over all findings followed by Group-Object.
function Select-SeverityGroup([object[]]$findings, [string]$severity) {
    @(foreach ($f in $findings) { if ($f.severity -eq $severity) { $f } }) |
        Sort-Object -Property $SortBy -Descending:($SortBy -eq 'modified')
}

# Severity groups (always arrays, even if empty)
$blacks  = @(Select-SeverityGroup $files 'Black')
$reds    = @(Select-SeverityGroup $files 'Red')
$yellows = @(Select-SeverityGroup $files 'Yellow')
$greens  = @(Select-SeverityGroup $files 'Green')

# Findings with any other severity (malformed lines) stay in the full output, listed first as before
$others = @()
if ($files.Count -gt ($blacks.Count + $reds.Count + $yellows.Count + $greens.Count)) {
    $knownSeverities = 'Black', 'Red', 'Yellow', 'Green'
    $others = @(@(foreach ($f in $files) { if ($f.severity -notin $knownSeverities) { $f } }) |
        Sort-Object -Property $SortBy -Descending:($SortBy -eq 'modified'))
}

# Full list: Black -> Red -> Yellow -> Green, each sorted by the -SortBy column
$fulloutput = $others + $blacks + $reds + $yellows + $greens

# Counts
$blackscount  = $blacks.Count
$redscount    = $reds.Count
$yellowscount = $yellows.Count
$greenscount  = $greens.Count



$filesum = $blackscount + $redscount + $yellowscount + $greenscount
Complete-CliStage

$formats = @(switch ($OutputFormat) {
    'all'     { 'TXT'; 'CSV'; 'JSON'; 'HTML' }
    'default' { 'TXT'; 'CSV'; 'HTML' }
    default   { $OutputFormat.ToUpperInvariant() }
})
$exportDescription = 'Writing ' + ($formats -join ', ')
if ($shareCount -gt 0) { $exportDescription += ' and share list' }
if ($SplitBySeverity) { $exportDescription += ' (including severity splits)' }
Start-CliStage '3/3' $exportDescription

if ($shareCount -gt 0) {
    $shares | Format-Table -AutoSize | Out-File -LiteralPath "$($outputname)_shares.txt" -Encoding UTF8
    Add-ReportFile "$($outputname)_shares.txt" 'Shares'
}

if ($filesum -lt 1) {
    throw 'No file findings identified. Check that the input contains Snaffler TSV output (-y).'
}

$reportGeneratedUtc = [DateTimeOffset]::UtcNow
$baseInfo | Add-Member -NotePropertyName Report_GeneratedUtc -NotePropertyValue $reportGeneratedUtc -Force
$baseInfo | Add-Member -NotePropertyName Parser_Duration -NotePropertyValue ($reportGeneratedUtc - $parserStart) -Force

$groups = @([pscustomobject]@{ Name = 'full'; Findings = $fulloutput })
if ($SplitBySeverity) {
    $groups += @(
        [pscustomobject]@{ Name = 'blacks'; Findings = $blacks }
        [pscustomobject]@{ Name = 'reds'; Findings = $reds }
        [pscustomobject]@{ Name = 'yellows'; Findings = $yellows }
        [pscustomobject]@{ Name = 'greens'; Findings = $greens }
    ) | Where-Object { $_.Findings.Count -gt 0 }
}
foreach ($group in $groups) {
    foreach ($format in $formats) {
        switch ($format) {
            'TXT'  { exporttxt $group.Findings $group.Name }
            'CSV'  { exportcsv $group.Findings $group.Name }
            'JSON' { exportjson $group.Findings $group.Name }
            'HTML' { exporthtml $group.Findings $group.Name }
        }
    }
}
if ($ShowGridView) {
    $fulloutput | Export-Csv -LiteralPath "$($outputname)_loot_gridview.csv" -Encoding UTF8 @csvTypeParam
    Add-ReportFile "$($outputname)_loot_gridview.csv" 'GridView'
}
Complete-CliStage

Write-FindingsSummary
if ($shareCount -eq 0) {
    Write-Host '[!] No shares found; no share list was written.' -ForegroundColor Yellow
}
Write-ReportFiles

if ($ExportBookmarks) {
    if ($shareCount -gt 0) {
        Write-Host ''
        Start-CliStage 'Explorer++' ("Exporting {0:N0} shares as bookmarks" -f $shareCount)
        explorerpp $shares
        Complete-CliStage
    } else {
        Write-Host '[!] Explorer++ bookmark export skipped: no shares available.' -ForegroundColor Yellow
    }
}
if ($ShowGridView) { gridview start }

Write-Host ''
Write-Host 'Completed successfully.' -ForegroundColor Green
} catch {
    if ($script:activeCliStage) {
        if ($VerbosePreference -eq 'Continue') {
            Write-Host "[$script:activeCliStage] failed" -ForegroundColor Red
        } else {
            Write-Host 'failed' -ForegroundColor Red
        }
        $script:activeCliStage = $null
    }
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    # List only outputs whose writes completed before the failure.
    Write-ReportFiles
    exit 1
}
