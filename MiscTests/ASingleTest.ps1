param (
  [int]$fenetre = 1,
  [ValidateRange(1,3000)][int]$QueryCount = 3000,
  [ValidateRange(1,3000)][int]$QueriesPerConnection = 10,
  [switch]$ShowTitles,
  [switch]$ChangeSpid,
  [string]$ChannelName,
  [ValidateSet('lpc','tcp')][string]$Transport = 'lpc',
  [switch]$Simulation
)
Set-Location $PSScriptRoot


# pre-requisites for the test: Download a copie of the StackOverflow2013 database from https://www.brentozar.com/archive/2015/10/how-to-download-the-stack-overflow-database-via-bittorrent/
# and restore it on a SQL Server instance. The database is about 10GB in size and the Posts table has about 30 million rows.
# a low privilege login is automaticaly created by the script LauchSQLStressTest.ps1 and is used to run the queries in this test.

# It is granted the SELECT permission on the Posts table through the command GRANT SELECT ON [dbo].[Posts] TO [guest]

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\StressProgress.ps1"
if ($fenetre -eq 0) { $fenetre = 1 }
$f = '{0:D3}' -f $fenetre
$channel = $null
$completed = $rows = $changes = $spid = 0
$planned = $QueryCount
$timer = [Diagnostics.Stopwatch]::new()
$nextReportMs = 250

# Les fonctions PowerShell voient les variables du script appelant. On prend
# une copie des valeurs courantes seulement au moment de la publication.
function Publish-ClientState([int]$State, [string]$Message) {
    Write-StressProgress $channel $fenetre $State $planned $completed $rows $spid $changes $timer.ElapsedMilliseconds -Message $Message
}

$stage = 'Initialisation'
try {
  if ($ChannelName) {
      $channel = Open-StressChannel -Name $ChannelName
      Publish-ClientState 0
  }
  if (!$Simulation) {
    $settings = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
    # lpc utilise la mémoire partagée de SQL Server sur ce poste. Chaque Open
    # crée encore une session SQL distincte, sans consommer de port TCP local.
    $settings['Data Source'] = "${Transport}:.\SQL2K19"
    $settings['Initial Catalog'] = 'StackOverflow2013'
    $settings['User ID'] = 'StackOverflowLowPrivUser'
    $settings['Password'] = '6SbCvzN>%p-?'
    $settings['Application Name'] = "FullQryAudit-Stress-Fen$f-PID$PID"
    # Each Open must create a physical login, even if SQL Server reuses the SPID.
    $settings['Pooling'] = $false
    $connectionString = $settings.ConnectionString
    $ids = New-Object 'System.Collections.Generic.List[int]'
    $connection = [System.Data.SqlClient.SqlConnection]::new($connectionString)
    try {
        $stage = 'Connexion initiale'
        $connection.Open()
        $stage = 'Sélection des identifiants'
        $command = $connection.CreateCommand()
        try {
          $command.CommandText = "SELECT TOP ($QueryCount) id FROM dbo.Posts TABLESAMPLE (50000 ROWS) WHERE Title IS NOT NULL ORDER BY id"
          $reader = $command.ExecuteReader()
          try {
            while ($reader.Read()) { $ids.Add($reader.GetInt32(0)) }
          } finally { $reader.Dispose() }
        } finally { $command.Dispose() }
    } finally { $connection.Dispose() }
    if ($ids.Count -eq 0) { throw 'No posts selected for this client.' }

    $planned = $ids.Count
  }

  if ($channel) {
      # On annonce prêt seulement après la sélection des identifiants. WaitOne
      # suspend le client sans boucle active pendant la préparation des autres.
      $stage = 'Attente du départ'
      Publish-ClientState 1
      if (!$channel.Gate.WaitOne(300000)) { throw 'Départ non reçu après cinq minutes.' }
  }
  $timer.Start()
  Publish-ClientState 2
  if ($Simulation) {
      # Exerce le vrai canal de communication sans connexion ni requête SQL.
      while ($completed -lt $planned) {
        Start-Sleep -Milliseconds 50
        $completed++
        $rows++
        if ($timer.ElapsedMilliseconds -ge $nextReportMs) {
          Publish-ClientState 2
          $nextReportMs = $timer.ElapsedMilliseconds + 250
        }
      }
  } else {

    $previousConnection = $null
    $previousSpid = $null
    $command = New-Object System.Data.SqlClient.SqlCommand
    $command.CommandTimeout = 0
    try {
        # Une connexion par groupe. Le dernier groupe peut être incomplet.
        # La séquence du client reste continue même quand son SPID change.
        while ($completed -lt $planned) {
          $groupEnd = [Math]::Min($planned, $completed + $QueriesPerConnection)
          $connection = [System.Data.SqlClient.SqlConnection]::new($connectionString)
          try {
            $stage = 'Ouverture de connexion'
            $connection.Open()
            $stage = 'Exécution et lecture'
            # In ChangeSpid mode the prior session stays open only until its replacement
            # has connected. Two simultaneous sessions cannot have the same SPID.
            if ($null -ne $previousConnection) {
              $previousConnection.Dispose()
              $previousConnection = $null
            }
            $command.Connection = $connection
            while ($completed -lt $groupEnd) {
              $id = $ids[$completed]
              $s = '{0:D5}' -f ($completed + 1)
              $command.CommandText = "/*$f-$s*/SELECT Fen=$f,Seq=$s,n=$completed, Login=suser_sname(),title, Spid=@@SPID FROM dbo.Posts Where id = $id"
              $reader = $command.ExecuteReader()
              try {
                if (!$reader.Read()) { throw "No post for Fen=$f Seq=$s Id=$id" }
                $login = $reader.GetString(3)
                $title = $reader.GetValue(4)
                $spid = $reader.GetValue(5)
                $rows++
                if ($null -ne $previousSpid -and $previousSpid -ne $spid) { $changes++ }
                $previousSpid = $spid
                if ($ShowTitles) { Write-Host $completed $login $title }
              } finally { $reader.Dispose() }
              $completed++
              # Une lecture de chronomètre par requête, au plus quatre publications
              # périodiques par seconde, même quand SQL Server répond très vite.
              if ($timer.ElapsedMilliseconds -ge $nextReportMs) {
                Publish-ClientState 2
                $nextReportMs = $timer.ElapsedMilliseconds + 250
              }
            }
            if ($ChangeSpid -and $completed -lt $planned) {
              $previousConnection = $connection
              $connection = $null
            }
          } finally {
            if ($null -ne $connection) { $connection.Dispose() }
          }
        }
    } finally {
        if ($null -ne $previousConnection) { $previousConnection.Dispose() }
        $command.Dispose()
    }
  }
  $timer.Stop()
  Publish-ClientState 3
  if (!$channel -and !$Simulation) {
      Write-Host ("{0} | queries {1}/{2} | rows {3} | SPID changes {4}/{5} | {6:N2} s" -f
        $settings['Application Name'], $completed, $ids.Count, $rows, $changes,
        [Math]::Max(0, [Math]::Ceiling($completed / $QueriesPerConnection)-1), $timer.Elapsed.TotalSeconds)
  }
} catch {
    $timer.Stop()
    # Conserver la cause avant que la fenêtre cachée du client disparaisse.
    $cause = $_.Exception.GetBaseException()
    $diagnostic = "$stage | $Transport | après $completed requêtes | $($cause.GetType().Name) | $($cause.Message)"
    Publish-ClientState 4 $diagnostic
    throw
} finally {
    if ($channel) { Close-StressChannel $channel }
}
