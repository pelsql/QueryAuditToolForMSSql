param(
  [ValidateRange(1,999)][int]$ClientCount = 20,
  [ValidateRange(1,3000)][int]$QueryCount = 3000,
  [ValidateRange(1,3000)][int]$QueriesPerConnection = 10,
  [switch]$ShowTitles,
  [switch]$AllowSpidReuse,
  # TCP permet de tester le chemin réseau. Une connexion physique par requête
  # peut épuiser les ports éphémères vers une même destination.
  [ValidateSet('lpc','tcp')][string]$Transport = 'lpc',
  [switch]$Simulation
)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
. "$PSScriptRoot\StressProgress.ps1"
$scriptPath = Join-Path $PSScriptRoot 'ASingleTest.ps1'
$reportPath = Join-Path $PSScriptRoot 'PerfTest.Md'
$reportDate = Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'
$mode = if ($Simulation) { 'Simulation' } else { "SQL Server ($Transport)" }
# En cas d’échec avant le départ, remplacer aussi le bilan du test précédent.
trap {
  if (!$reportSaved) {
    Set-Content -LiteralPath $reportPath -Encoding UTF8 -Value "# Essai interrompu — $reportDate`r`n`r`n$mode — $($_.Exception.Message)"
  }
  throw
}
$reportSaved = $false
# Lire la configuration une fois, sans ouvrir une connexion SQL de mesure.
function Get-StressTcpPort {
  try {
    $root = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server'
    $instance = (Get-ItemProperty "$root\Instance Names\SQL").SQL2K19
    $tcp = Get-ItemProperty "$root\$instance\MSSQLServer\SuperSocketNetLib\Tcp"
    if ($tcp.ListenOnAllIPs -ne 1) { return }
    $all = Get-ItemProperty "$($tcp.PSPath)\IPAll"
    if ($all.TcpDynamicPorts -and $all.TcpPort) { return }
    $port = [int]($all.TcpDynamicPorts + $all.TcpPort)
    if ($port -gt 0 -and $port -le 65535) { return $port }
  } catch { return }
}

function Get-StressTimeWait {
  param([int]$Port)
  try {
    # Une seule lecture de la table TCP. Le port distant identifie le côté
    # client. Les autres applications qui visent cette instance comptent aussi.
    $network = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties()
    $count = 0
    foreach ($connection in $network.GetActiveTcpConnections()) {
      if ($connection.State -ne [Net.NetworkInformation.TcpState]::TimeWait) { continue }
      if ($Port) {
        $remote = $connection.RemoteEndPoint
        if ($remote.Port -ne $Port) { continue }
        if (![Net.IPAddress]::IsLoopback($remote.Address) -and
            !$remote.Address.Equals($connection.LocalEndPoint.Address)) { continue }
      }
      $count++
    }
    return $count
  } catch { return 'n/d' }
}

if ($Transport -eq 'tcp') {
  $port = Get-StressTcpPort
  $scope = if ($port) { "vers SQL2K19 local (port $port)" } else { 'machine entière (port SQL inconnu)' }
  $before = Get-StressTimeWait -Port $port
  $peak = $before
  Write-Host "TIME_WAIT $scope · avant lancement $before"
}
if (!$Simulation) {
Import-Module .\Invoke-SqlQueries.psm1

$sql = "GRANT CONNECT TO GUEST"
Invoke-SqlQueries -ServerInstance '.\SQL2K19' -Database StackOverflow2013 -Queries $sql -ThrowExceptionOnError -GetResultSet 0 -Verbose

$sql = 
"If SUSER_SID('StackOverflowLowPrivUser') IS NULL 
    Exec 
    (
    'create login StackOverflowLowPrivUser
    With Password = ''6SbCvzN>%p-?''
       , DEFAULT_DATABASE = Tempdb, DEFAULT_LANGUAGE=US_ENGLISH
       , CHECK_EXPIRATION = OFF, CHECK_POLICY = OFF'
    )
"
Invoke-SqlQueries -ServerInstance '.\SQL2K19' -Database StackOverflow2013 -Queries $sql -ThrowExceptionOnError -GetResultSet 0 -Verbose

$sql = "Grant select on dbo.Posts to guest"
Invoke-SqlQueries -ServerInstance '.\SQL2K19' -Database StackOverflow2013 -Queries $sql -ThrowExceptionOnError -GetResultSet 0 -Verbose


}

# Chaque exécution possède son propre espace de noms. Deux tests simultanés
# ne peuvent donc ni mélanger leurs compteurs ni se donner le départ.
$name = 'Local\FullQryAudit-' + [guid]::NewGuid().ToString('N')
$channel = Open-StressChannel -Name $name -ClientCount $ClientCount
$clients = [Collections.Generic.List[Diagnostics.Process]]::new()
$states = @('Préparation','Prêt','En cours','Terminé','Erreur')
$clock = [Diagnostics.Stopwatch]::new()
$startup = [Diagnostics.Stopwatch]::StartNew()
$style = if ($ShowTitles) { 'Minimized' } else { 'Hidden' }
try {
  for ($i = 1; $i -le $ClientCount; $i++) {
    $clientArgs = @('-NoProfile', '-NonInteractive', '-File', ('"{0}"' -f $scriptPath),
                    '-fenetre', $i, '-QueryCount', $QueryCount, '-QueriesPerConnection', $QueriesPerConnection,
                    '-ChannelName', $name, '-Transport', $Transport)
    if (!$AllowSpidReuse) { $clientArgs += '-ChangeSpid' }
    if ($ShowTitles) { $clientArgs += '-ShowTitles' }
    if ($Simulation) { $clientArgs += '-Simulation' }
    # -PassThru permet de détecter une sortie sans publication finale, même si
    # le client a échoué avant de pouvoir ouvrir la mémoire partagée.
    $clients.Add((Start-Process powershell.exe -WindowStyle $style -ArgumentList $clientArgs -PassThru))
    #Start-Process powershell  -ArgumentList "-NoExit", "-File", $scriptPath, "-fenetre $i"
  }

  while ($true) {
    $ready = $finished = $errors = $done = $planned = $rows = $longestMs = 0
    $display = [Text.StringBuilder]::new()
    # Garder uniquement les résultats des clients sortis. On écrit le fichier
    # en une seule fois après la mesure, sans journaliser les rafraîchissements.
    $finalRows = [Text.StringBuilder]::new()
    $details = [Text.StringBuilder]::new()
    [void]$display.AppendLine("Transport SQL = $Transport | Requêtes/connexion = $QueriesPerConnection | Simulation = $([bool]$Simulation)")
    [void]$display.AppendLine('Client    PID  État          Requêtes       %   Req/s    SPID   Chang.   Err.')
    for ($i = 1; $i -le $ClientCount; $i++) {
      $process = $clients[$i-1]
      $exited = $process.HasExited
      $r = Read-StressProgress $channel $i
      if ($exited) {
        $finished++
        if ($process.ExitCode -ne 0 -or $r.State -ne 3) {
          $r.State = 4
          $r.Errors = 1
        }
      }
      if ($r.State -eq 1) { $ready++ }
      if (!$r.Planned) { $r.Planned = $QueryCount }
      $errors += $r.Errors
      if ($r.Errors) {
        $reason = $r.Message
        if (!$reason) { $reason = "Sortie du processus sans diagnostic. Code $($process.ExitCode)" }
        [void]$details.AppendLine(("Client {0:D3} | {1}" -f $i,$reason))
      }
      $done += $r.Done
      $planned += $r.Planned
      $rows += $r.Rows
      $longestMs = [Math]::Max([long]$longestMs, [long]$r.ElapsedMs)
      # Le débit client est une moyenne depuis son départ. Le débit global
      # utilise le temps mural commun, sans additionner les durées parallèles.
      $rate = if ($r.ElapsedMs) { 1000.0 * $r.Done / $r.ElapsedMs } else { 0 }
      if ($exited) {
        [void]$finalRows.AppendLine(('| {0:D3} | {1} | {2} | {3}/{4} | {5:N1} | {6:N1} | {7} | {8} | {9} |' -f
          $i,$process.Id,$states[$r.State],$r.Done,$r.Planned,(100.0*$r.Done/$r.Planned),$rate,$r.Spid,$r.Changes,$r.Errors))
      }
      [void]$display.AppendLine(('{0:D3}    {1,6}  {2,-11} {3,5}/{4,-5} {5,6:N1} {6,7:N1} {7,7} {8,8} {9,6}' -f
        $i,$process.Id,$states[$r.State],$r.Done,$r.Planned,(100.0*$r.Done/$r.Planned),$rate,$r.Spid,$r.Changes,$r.Errors))
    }
    if ($Transport -eq 'tcp') {
      # Échantillonner au rythme du tableau, jamais dans les processus clients.
      $current = Get-StressTimeWait -Port $port
      if ($current -is [int] -and ($peak -isnot [int] -or $current -gt $peak)) { $peak = $current }
      $tcpSummary = "TIME_WAIT $scope · avant lancement $before · dernière mesure $current · pic observé $peak"
      [void]$display.AppendLine($tcpSummary)
    }
    if (!$clock.IsRunning) {
      [void]$display.AppendLine("Clients prêts : $ready/$ClientCount")
      if ($errors) { throw ("Échec de préparation. Départ annulé." + [Environment]::NewLine + $details.ToString()) }
      if ($startup.Elapsed.TotalSeconds -gt 240) { throw 'Préparation trop longue. Départ annulé.' }
      if ($ready -eq $ClientCount) {
        $clock.Start()
        [void]$channel.Gate.Set()
      }
    }
    $seconds = $clock.Elapsed.TotalSeconds
    # Au dernier affichage, exclure le délai de rafraîchissement du tableau.
    # Le maximum des durées clients estime la durée depuis le départ commun.
    if ($finished -eq $ClientCount -and !$errors) { $seconds = $longestMs / 1000.0 }
    $totalRate = if ($seconds) { $done / $seconds } else { 0 }
    [void]$display.AppendLine(('Total {0}/{1} ({2:N1} %) | {3} lignes | {4:N1} req/s | {5:N1} s | erreurs {6}' -f
      $done,$planned,(100.0*$done/$planned),$rows,$totalRate,$seconds,$errors))
    if ($Host.Name -eq 'ConsoleHost' -and ![Console]::IsOutputRedirected) { Clear-Host }
    Write-Host $display.ToString()
    if ($errors) { Write-Host $details.ToString() -ForegroundColor Red }
    if ($finished -eq $ClientCount) { break }
    Start-Sleep -Milliseconds 1000
  }
  $report = @(
    "# Résultat du test de performance — $reportDate"
    ''
    "$mode · $ClientCount clients · $QueriesPerConnection requêtes par connexion"
    if ($Transport -eq 'tcp') {
      ''
      $tcpSummary
    }
    ''
    '| Client | PID | État | Requêtes | % | Req/s | SPID | Changements de SPID | Erreurs |'
    '|---:|---:|:---|---:|---:|---:|---:|---:|---:|'
    $finalRows.ToString().TrimEnd()
    ''
    ('**Total** — {0}/{1} ({2:N1} %) · {3} lignes · **{4:N1} req/s** · {5:N1} s · erreurs {6}' -f
      $done,$planned,(100.0*$done/$planned),$rows,$totalRate,$seconds,$errors)
  )
  Set-Content -LiteralPath $reportPath -Value $report -Encoding UTF8
  $reportSaved = $true
  Write-Host "Rapport enregistré dans $reportPath"
  if ($errors) { throw "$errors client(s) en erreur." }
} finally {
  # Une interruption du lanceur ne doit pas laisser de clients cachés en charge.
  foreach ($process in $clients) {
    if (!$process.HasExited) { $process.Kill() }
    $process.Dispose()
  }
  Close-StressChannel $channel
}
