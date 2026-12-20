cls
Set-Location D:\_SQL\QueryAuditToolForMSSql\MiscTests
Read-Host "Premier lot evenements  " | Out-Null
.\LauchSQLStressTest.ps1 -Transport tcp -ClientCount 20 -QueryCount 3000 -QueriesPerConnection 10
Read-Host "Second lot evenements  " | Out-Null
.\LauchSQLStressTest.ps1 -Transport tcp -ClientCount 20 -QueryCount 3000 -QueriesPerConnection 10

Read-Host "Appuyez sur Entrée Stopper XE" | Out-Null

Import-Module .\Invoke-SqlQueries.psm1 -Force

Invoke-SqlQueries -ServerInstance '.\SQL2K19' `
    -Database master `
    -Queries 'ALTER EVENT SESSION [FullQryAudit] ON SERVER STATE = STOP;' `
    -GetResultSet 0 `
    -ThrowExceptionOnError

Read-Host "Appuyez pour BKP des fichiers  XE" | Out-Null

$source = 'D:\Audit\FullQryAudit_mauricesql_SQL2K19\XEL'
$destination = Join-Path $source 'BKP'

New-Item -ItemType Directory -Path $destination -Force | Out-Null

Get-ChildItem -LiteralPath $source -Filter '*.xel' -File |
    Move-Item -Destination $destination

Read-Host "Repart session  XE" | Out-Null

Invoke-SqlQueries -ServerInstance '.\SQL2K19' `
    -Database master `
    -Queries 'ALTER EVENT SESSION [FullQryAudit] ON SERVER STATE = Start;' `
    -GetResultSet 0 `
    -ThrowExceptionOnError

Read-Host "Autre paquet evenements " | Out-Null

Read-Host "3eme lot evenements  " | Out-Null
.\LauchSQLStressTest.ps1 -Transport tcp -ClientCount 20 -QueryCount 3000 -QueriesPerConnection 10
Read-Host "4eme lot evenements  " | Out-Null
.\LauchSQLStressTest.ps1 -Transport tcp -ClientCount 20 -QueryCount 3000 -QueriesPerConnection 10

Read-Host "Restore des fichiers  " | Out-Null

$destination = 'D:\Audit\FullQryAudit_mauricesql_SQL2K19\XEL'
$source = Join-Path $destination 'BKP'

Get-ChildItem -LiteralPath $source -Filter '*.xel' -File |
    Move-Item -Destination $destination -PassThru |
    Select-Object -ExpandProperty Name

Read-Host "Observe fichiers"    