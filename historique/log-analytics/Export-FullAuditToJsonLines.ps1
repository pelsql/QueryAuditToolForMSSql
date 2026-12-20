#requires -Version 7.0
<#
.SYNOPSIS
Exporte FullAudit en JSONL UTF-8, sans charger le résultat complet en mémoire.
.EXAMPLE
.\Export-FullAuditToJsonLines.ps1 -ServerInstance '.\SQL2K19' -Database FullQryAudit -OutputDirectory 'D:\AuditExports'
.NOTES
Authentification Windows. Lecture seule de FullAudit : aucune purge ni modification SQL.
Export de test autonome, sans intégration à Azure Monitor Agent. Ne pas publier par
renommage dans un répertoire surveillé par cet agent sans adapter son protocole.
Exporte toutes les colonnes de la journée du plus ancien événement présent.
DateStart retournée par SQL fournit la date du nom de fichier. Aucune suppression SQL.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $ServerInstance,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $Database,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $OutputDirectory,
    [ValidateRange(0, 2147483647)][int] $CommandTimeoutSeconds = 0,
    [ValidateRange(4096, 16777216)][int] $BufferSizeBytes = 1048576,
    # À utiliser seulement si le certificat SQL de l'environnement de test n'est pas approuvé.
    [switch] $TrustServerCertificate
)

$ErrorActionPreference = 'Stop'
$outputFolder = [System.IO.Directory]::CreateDirectory($OutputDirectory).FullName
$sourceName = ($ServerInstance -replace '[^a-zA-Z0-9_.-]', '_')
$exportId = [Guid]::NewGuid().ToString('N')
$finalPath = $null
$partialPath = $null

$builder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new()
$builder['Data Source'] = $ServerInstance
$builder['Initial Catalog'] = $Database
$builder['Integrated Security'] = $true
$builder['Application Name'] = 'QueryAuditTool JSONL export'
$builder['Connect Timeout'] = 15
$builder['Encrypt'] = $true
$builder['TrustServerCertificate'] = $TrustServerCertificate.IsPresent

$connection = [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString)
$command = $connection.CreateCommand()
$command.CommandTimeout = $CommandTimeoutSeconds
$command.CommandText = @'
SET NOCOUNT ON;
Select
 DateStart, jsonline = (Select A.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
From
  (
  select Top 1
    DateStart=Convert(date, Event_time)
  , DateOffSet=DATEPART(TZOFFSET, Event_Time)
  From FullAudit
  Order by event_time
  ) as Today
  CROSS APPLY (select TodayTs=TODATETIMEOFFSET(DateStart, DateOffSet) ) as TodayTs
  JOIN
  FullAudit as A
  ON A.event_time >= TodayTs And A.Event_time < DATEADD(Day, 1, TodayTs)
'@

$reader = $null
$fileStream = $null
$writer = $null
[long] $rowCount = 0
$totalTimer = [System.Diagnostics.Stopwatch]::StartNew()
$exportTimer = [System.Diagnostics.Stopwatch]::new()

try {
    $connection.Open()
    $exportTimer.Start()
    $reader = $command.ExecuteReader([System.Data.CommandBehavior]::SequentialAccess)
    if (-not $reader.Read()) {
        # Aucun fichier vide à nommer arbitrairement avec la date d'exécution.
        while ($reader.NextResult()) {
            while ($reader.Read()) { }
        }
        $exportTimer.Stop()
        $totalTimer.Stop()
        [pscustomobject]@{
            FilePath = $null
            DateStart = $null
            Rows = 0
            Bytes = 0
            MiB = 0
            ExportSeconds = [Math]::Round($exportTimer.Elapsed.TotalSeconds, 3)
            TotalSeconds = [Math]::Round($totalTimer.Elapsed.TotalSeconds, 3)
            RowsPerSecond = 0
            MiBPerSecond = 0
        }
        return
    }
    # Première colonne lue avant le JSON pour respecter SequentialAccess.
    $dateStart = $reader.GetDateTime(0)
    $dateLabel = $dateStart.ToString('yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture)
    $fileName = "FullAudit_${sourceName}_${dateLabel}_${exportId}.jsonl"
    $finalPath = [System.IO.Path]::Combine($outputFolder, $fileName)
    $partialPath = "$finalPath.partial"
    # CreateNew évite tout écrasement ; le fichier partiel est conservé en cas d'erreur.
    $fileStream = [System.IO.FileStream]::new(
        $partialPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write,
        [System.IO.FileShare]::None, $BufferSizeBytes, [System.IO.FileOptions]::SequentialScan)
    $writer = [System.IO.StreamWriter]::new(
        $fileStream, [System.Text.UTF8Encoding]::new($false), 65536, $true)
    $writer.NewLine = "`n"
    $writer.AutoFlush = $false

    # Aucun DataTable, tableau PowerShell, pipeline ou ConvertTo-Json par événement.
    do {
        $writer.WriteLine($reader.GetString(1))
        $rowCount++
    } while ($reader.Read())
    # Consommer aussi la fin de réponse pour ne pas ignorer une erreur SQL tardive.
    while ($reader.NextResult()) {
        while ($reader.Read()) { }
    }
    $reader.Dispose()
    $reader = $null
    $writer.Flush()
    $writer.Dispose()
    $writer = $null
    # Flush(true) demande également la vidange des tampons du système vers le disque.
    $fileStream.Flush($true)
    $fileStream.Dispose()
    $fileStream = $null
    [System.IO.File]::Move($partialPath, $finalPath)
    $exportTimer.Stop()
    $totalTimer.Stop()

    $bytes = [System.IO.FileInfo]::new($finalPath).Length
    $seconds = $exportTimer.Elapsed.TotalSeconds
    [pscustomobject]@{
        FilePath = $finalPath
        DateStart = $dateStart.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        Rows = $rowCount
        Bytes = $bytes
        MiB = [Math]::Round($bytes / 1MB, 2)
        ExportSeconds = [Math]::Round($seconds, 3)
        TotalSeconds = [Math]::Round($totalTimer.Elapsed.TotalSeconds, 3)
        RowsPerSecond = if ($seconds -gt 0) { [Math]::Round($rowCount / $seconds) } else { 0 }
        MiBPerSecond = if ($seconds -gt 0) { [Math]::Round($bytes / 1MB / $seconds, 2) } else { 0 }
    }
}
catch {
    Write-Warning "Export incomplet ($rowCount lignes écrites). Un éventuel fichier partiel est conservé : $partialPath"
    throw
}
finally {
    if ($null -ne $reader) { $reader.Dispose() }
    if ($null -ne $writer) { $writer.Dispose() }
    if ($null -ne $fileStream) { $fileStream.Dispose() }
    $command.Dispose()
    $connection.Dispose()
}
