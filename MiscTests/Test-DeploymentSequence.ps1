#Requires -Version 5.1
<#
Verifie le lanceur sans connexion SQL, acces AD, creation de fichier ou modification d'ACL.
Les commandes externes sont remplacees dans la portee de ce test uniquement.
ScriptDomPath, facultatif, permet aussi d'analyser chaque lot SQL genere.
#>
[CmdletBinding()]
param([string]$ScriptDomPath)
$ErrorActionPreference = 'Stop'
$deploymentScript = Join-Path (Split-Path $PSScriptRoot -Parent) 'Deploy-FullQryAudit.ps1'
$global:FullQryAuditDeploymentTestState = @{ SqlParser=$null; Events=$null; FailPreparation=$false; FailInstallation=$null; DomainScenario=$false; ConsumerAccount=$null; SourceIdentity=$null }
if ($ScriptDomPath) {
    Add-Type -LiteralPath $ScriptDomPath
    $global:FullQryAuditDeploymentTestState.SqlParser = [Microsoft.SqlServer.TransactSql.ScriptDom.TSql160Parser]::new($true)
}
function Assert-Deployment([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Import-Module { param($Name, [switch]$Force, $ErrorAction) }
function Invoke-SqlQueries {
    [CmdletBinding()]
    param($ServerInstance, $Database, $Queries, $InputFile, [switch]$ThrowExceptionOnError)
    if ($InputFile) { $Queries = Get-Content -LiteralPath $InputFile -ReadCount 0 | Out-String }
    $global:FullQryAuditDeploymentTestState.Events.Add([pscustomobject]@{ Kind='SQL'; Server=$ServerInstance; Database=$Database; Query=$Queries; InputFile=$InputFile })
    if ($global:FullQryAuditDeploymentTestState.SqlParser) {
        $errors = $null
        $reader = [IO.StringReader]::new($Queries)
        $null = $global:FullQryAuditDeploymentTestState.SqlParser.Parse($reader, [ref]$errors)
        $reader.Dispose()
        if ($errors.Count) { throw ($errors | ForEach-Object { "SQL line $($_.Line): $($_.Message)" } | Out-String) }
    }
    if ($global:FullQryAuditDeploymentTestState.FailPreparation -and $Queries.Contains('CREATE TABLE tempdb.dbo.ConsumerOptions')) {
        throw 'Simulated consumer options failure'
    }
    if ($InputFile -and (Split-Path -Leaf $InputFile) -eq $global:FullQryAuditDeploymentTestState.FailInstallation) {
        throw 'Simulated installation failure'
    }
    if ($Queries.Contains("SERVERPROPERTY('ServerName')") -and $Queries.Contains('physicalMachineName')) {
        $isProducer = $ServerInstance -eq 'SOURCE\ADM'
        $canonical = if ($isProducer) { $global:FullQryAuditDeploymentTestState.SourceIdentity } else { 'SQL-AUDIT\ADM' }
        $machine = if ($global:FullQryAuditDeploymentTestState.DomainScenario) { if ($isProducer) { 'MOCK-PRODUCER' } else { 'MOCK-CONSUMER' } } else { 'MOCK-SHARED' }
        return [pscustomobject]@{sourceServer=$canonical; machineName=$machine; physicalMachineName=$machine}
    }
    if ($Queries.Contains('FROM sys.dm_server_services')) {
        $account = if ($ServerInstance -eq 'SOURCE\ADM') { 'NT SERVICE\MSSQL$ADM' } else { $global:FullQryAuditDeploymentTestState.ConsumerAccount }
        return [pscustomobject]@{service_account=$account}
    }
}
function Invoke-Command {
    [CmdletBinding()]
    param($ComputerName, $ScriptBlock, $ArgumentList)
    $body = $ScriptBlock.ToString()
    $kind = if ($body.Contains('FullQryAudit:create-directories')) { 'Directories' }
        elseif ($body.Contains('FullQryAudit:set-access')) { 'Access' }
        elseif ($body.Contains('FullQryAudit:discover-host')) { 'Host' }
        else { throw 'Unexpected remote command' }
    $global:FullQryAuditDeploymentTestState.Events.Add([pscustomobject]@{Kind=$kind; Server=$ComputerName; Arguments=$ArgumentList})
    if ($kind -eq 'Host') {
        return [pscustomobject]@{Name=$ComputerName; Domain='example.test'; PartOfDomain=$global:FullQryAuditDeploymentTestState.DomainScenario}
    }
}
function Get-ADDomain { param($Identity, $ErrorAction); [pscustomobject]@{DNSRoot='example.test';NetBIOSName='EXAMPLE';UsersContainer='CN=Users,DC=example,DC=test'} }
function Get-ADGroup { param($Filter, $Server, $ErrorAction); [pscustomobject]@{GroupCategory='Security';GroupScope='Global';DistinguishedName='CN=FullQryAuditConsumers,DC=example,DC=test'} }
function Get-ADComputer { param($Identity, $Server, $ErrorAction); [pscustomobject]@{SamAccountName=$Identity;DistinguishedName='CN=Consumer,DC=example,DC=test'} }
function Get-ADObject { param($Filter, $Server, $ErrorAction); [pscustomobject]@{SamAccountName='SvcAudit$';DistinguishedName='CN=SvcAudit,DC=example,DC=test'} }
function Get-ADGroupMember { param($Identity, $Server, $ErrorAction) }
function Add-ADGroupMember {
    param($Identity, $Members, $Server, $ErrorAction)
    $global:FullQryAuditDeploymentTestState.Events.Add([pscustomobject]@{Kind='GroupMember';Member=$Members.SamAccountName})
}

$arguments = @{
    SourceServer='SOURCE\ADM'; ConsumerServer='CONSUMER\ADM'
    AuditDirectory="D:\Audit d'ADM"; EmailForAlert="dba.o'neil@example.test"
    mailServer_name='smtp.example.test'; RetentionPeriodDays=90
    MaxSpaceInGB_ForExEventSessTargetFiles=12
}
$firstInstancePath = $null
foreach ($scenario in @('PrepareOnlyLocal','PrepareOnlySecondInstance','InstallLocal','PrepareOnlyDomainComputer','PrepareOnlyDomainGmsa','PreparationFailure','ProducerFailure','ConsumerFailure')) {
    $global:FullQryAuditDeploymentTestState.Events = [Collections.Generic.List[object]]::new()
    $global:FullQryAuditDeploymentTestState.DomainScenario = $scenario -like '*Domain*'
    $global:FullQryAuditDeploymentTestState.ConsumerAccount = if ($scenario -eq 'PrepareOnlyDomainGmsa') { 'EXAMPLE\SvcAudit$' } else { 'NT SERVICE\MSSQL$CONSUMER' }
    $global:FullQryAuditDeploymentTestState.FailPreparation = $scenario -eq 'PreparationFailure'
    $global:FullQryAuditDeploymentTestState.FailInstallation = switch ($scenario) {
        'ProducerFailure' { 'QueryAuditToolForMSSql.Producer.sql' }
        'ConsumerFailure' { 'QueryAuditToolForMSSql.Consumer.sql' }
        default { $null }
    }
    $global:FullQryAuditDeploymentTestState.SourceIdentity = if ($scenario -eq 'PrepareOnlySecondInstance') { 'SQL01\ADM2' } else { 'SQL01\ADM' }
    $expectedDatabase = 'FullQryAudit_' + $global:FullQryAuditDeploymentTestState.SourceIdentity.Replace('\', '_')
    $only = $scenario -notin @('InstallLocal','ProducerFailure','ConsumerFailure')
    $failed = $false
    try { $result = & $deploymentScript @arguments -PrepareOnly:$only 6>$null }
    catch {
        $expectedError = if ($global:FullQryAuditDeploymentTestState.FailPreparation) { 'Simulated consumer options failure' }
            elseif ($global:FullQryAuditDeploymentTestState.FailInstallation) { 'Simulated installation failure' }
            else { $null }
        if (-not $expectedError -or $_.Exception.Message -ne $expectedError) { throw }
        $failed = $true
    }
    $producerRuns = @($global:FullQryAuditDeploymentTestState.Events | Where-Object { $_.Kind -eq 'SQL' -and $_.Query.Contains('CREATE or Alter TRIGGER LogonFullQryAuditTrigger') })
    foreach ($run in $producerRuns) {
        $start = $run.Query.IndexOf('Select @Sql=[StartExtendedSession]')
        $capture = $run.Query.IndexOf('OPEN InitialLogins;')
        $emit = $run.Query.IndexOf('EXEC @EventResult = sys.sp_trace_generateevent')
        $finish = $run.Query.IndexOf('DEALLOCATE InitialLogins;')
        $trigger = $run.Query.IndexOf('CREATE or Alter TRIGGER LogonFullQryAuditTrigger')
        Assert-Deployment (0 -le $start -and $start -lt $capture -and $capture -lt $emit -and $emit -lt $finish -and $finish -lt $trigger) 'Expected XE start, initial LoginTrace events, then LOGON.'
    }
    $consumerRuns = @($global:FullQryAuditDeploymentTestState.Events | Where-Object { $_.Kind -eq 'SQL' -and $_.Query.Contains('Create or Alter Proc dbo.CompleteQueryAuditWithConnectionInfo') })
    $cleanupRuns = @($global:FullQryAuditDeploymentTestState.Events | Where-Object { $_.Kind -eq 'SQL' -and $_.Query -match 'DELETE FROM tempdb\.dbo\.(ProducerOptions|ConsumerOptions)' })
    if ($only -or $failed) {
        Assert-Deployment ($cleanupRuns.Count -eq 0) 'Options were removed in PrepareOnly mode or after failure.'
    }
    if ($global:FullQryAuditDeploymentTestState.FailInstallation) {
        Assert-Deployment $failed 'Installation error was swallowed.'
        Assert-Deployment ($producerRuns.Count -eq 1) 'Producer script was not attempted.'
        $expectedConsumerRuns = if ($scenario -eq 'ConsumerFailure') { 1 } else { 0 }
        Assert-Deployment ($consumerRuns.Count -eq $expectedConsumerRuns) 'Installation continued after producer failure.'
        continue
    }
    if ($global:FullQryAuditDeploymentTestState.FailPreparation) {
        Assert-Deployment $failed 'Preparation error was swallowed.'
        Assert-Deployment ($producerRuns.Count -eq 0 -and $consumerRuns.Count -eq 0) 'Scripts ran after failed preparation.'
        Assert-Deployment (@($global:FullQryAuditDeploymentTestState.Events | Where-Object Kind -eq 'Directories').Count -eq 0) 'Windows changes continued after failed SQL preparation.'
        continue
    }
    Assert-Deployment ($result.ConsumerDatabase -eq $expectedDatabase) 'Database not derived from actual producer identity.'
    Assert-Deployment ($result.UNCPath -eq ('\\MOCK-SHARED\' + $expectedDatabase) -or $result.UNCPath -eq ('\\MOCK-PRODUCER\' + $expectedDatabase)) 'Incorrect UNC derivation.'
    $expectedXelPath = $arguments.AuditDirectory + '\' + $expectedDatabase + '\XEL'
    Assert-Deployment ($result.XelDirectory -eq $expectedXelPath) 'XEL directory must be derived from the producer instance.'
    if ($scenario -eq 'PrepareOnlyLocal') { $firstInstancePath = $result.XelDirectory }
    if ($scenario -eq 'PrepareOnlySecondInstance') {
        Assert-Deployment ($result.XelDirectory -ne $firstInstancePath) 'Two instances on the same host share the same XEL directory.'
    }
    Assert-Deployment (@($global:FullQryAuditDeploymentTestState.Events | Where-Object Kind -eq 'Directories').Count -eq 1) 'Preparation did not create directories.'
    Assert-Deployment (@($global:FullQryAuditDeploymentTestState.Events | Where-Object Kind -eq 'Access').Count -eq 1) 'Preparation did not configure access.'
    $directories = @($global:FullQryAuditDeploymentTestState.Events | Where-Object Kind -eq 'Directories')[0]
    $access = @($global:FullQryAuditDeploymentTestState.Events | Where-Object Kind -eq 'Access')[0]
    Assert-Deployment ($directories.Arguments[1] -eq $expectedXelPath -and $access.Arguments[0] -eq $expectedXelPath) 'Directory preparation and access must target this instance.'
    $producerOptionsSql = @($global:FullQryAuditDeploymentTestState.Events | Where-Object { $_.Kind -eq 'SQL' -and $_.Query.Contains('CREATE TABLE tempdb.dbo.ProducerOptions') })[0].Query
    Assert-Deployment ($producerOptionsSql.Contains($expectedXelPath.Replace("'", "''"))) 'Producer options do not contain the instance XEL directory.'
    $databasePrep = @($global:FullQryAuditDeploymentTestState.Events | Where-Object { $_.Kind -eq 'SQL' -and $_.Query.Contains('CREATE DATABASE [' + $expectedDatabase + ']') })
    Assert-Deployment ($databasePrep.Count -eq 1) 'PrepareOnly must also prepare the destination database.'
    $optionsSql = @($global:FullQryAuditDeploymentTestState.Events | Where-Object { $_.Kind -eq 'SQL' -and $_.Query.Contains('CREATE TABLE tempdb.dbo.ConsumerOptions') })[0].Query
    Assert-Deployment ($optionsSql.Contains("dba.o''neil@example.test")) 'SQL literal escaping failed.'
    if ($only) {
        Assert-Deployment ($producerRuns.Count -eq 0 -and $consumerRuns.Count -eq 0) 'PrepareOnly executed installation scripts.'
        Assert-Deployment (-not $result.InstallationScriptsExecuted) 'PrepareOnly result is incorrect.'
        $xeRuns = @($global:FullQryAuditDeploymentTestState.Events | Where-Object { $_.Kind -eq 'SQL' -and $_.Query.Contains('CREATE TABLE #PrepareXEOnly') })
        Assert-Deployment ($xeRuns.Count -eq 1) 'PrepareOnly must redefine XE exactly once.'
        Assert-Deployment (!$xeRuns[0].Query.Contains('InitialLogins')) 'PrepareOnly must not collect logins.'
        Assert-Deployment ($xeRuns[0].Server -eq $arguments.SourceServer -and $xeRuns[0].Database -eq 'master') 'XE preparation targeted the wrong instance or database.'
        Assert-Deployment ($xeRuns[0].Query.Contains('Select @Sql=[StopExtendedSession]') -and $xeRuns[0].Query.Contains('Select @Sql=[CreateExtendedSession]')) 'XE stop/recreate actions are missing.'
        Assert-Deployment ($xeRuns[0].Query.Contains('STARTUP_STATE=ON')) 'Preparation must preserve automatic startup.'
        Assert-Deployment ($xeRuns[0].Query.Contains("IF OBJECT_ID(N'tempdb..#PrepareXEOnly', N'U') IS NULL")) 'XE start must be conditional.'
        Assert-Deployment ($global:FullQryAuditDeploymentTestState.Events.IndexOf($xeRuns[0]) -gt $global:FullQryAuditDeploymentTestState.Events.IndexOf($databasePrep[0])) 'XE ran before preparation completed.'
        Assert-Deployment ($result.XeDefinitionPrepared -and -not $result.XeCaptureStarted) 'Incorrect XE preparation status.'
    } else {
        Assert-Deployment ($cleanupRuns.Count -eq 2) 'Successful installation must clean both options rows.'
        foreach ($cleanup in $cleanupRuns) {
            $table = if ($cleanup.Server -eq $arguments.SourceServer) { 'ProducerOptions' }
                elseif ($cleanup.Server -eq $arguments.ConsumerServer) { 'ConsumerOptions' }
                else { throw 'Options cleanup targeted an unexpected server.' }
            $expectedCleanup = 'DELETE FROM tempdb.dbo.' + $table + " WHERE sourceServer = N'" + $global:FullQryAuditDeploymentTestState.SourceIdentity.Replace("'", "''") + "';"
            Assert-Deployment (($cleanup.Query -replace '\s+', ' ').Trim() -eq $expectedCleanup) 'Cleanup must delete only this producer row, preserving other producers and the table.'
            Assert-Deployment ($global:FullQryAuditDeploymentTestState.Events.IndexOf($cleanup) -gt $global:FullQryAuditDeploymentTestState.Events.IndexOf($consumerRuns[0])) 'Options cleanup ran before consumer installation.'
        }
        Assert-Deployment ($producerRuns.Count -eq 1 -and $consumerRuns.Count -eq 1) 'Normal mode did not execute both scripts exactly once.'
        Assert-Deployment ((Split-Path -Leaf $producerRuns[0].InputFile) -eq 'QueryAuditToolForMSSql.Producer.sql') 'Producer must use InputFile.'
        Assert-Deployment ((Split-Path -Leaf $consumerRuns[0].InputFile) -eq 'QueryAuditToolForMSSql.Consumer.sql') 'Consumer must use InputFile.'
        Assert-Deployment ($producerRuns[0].Database -eq 'master') 'Producer ran in the wrong database.'
        Assert-Deployment ($consumerRuns[0].Database -eq $result.ConsumerDatabase) 'Consumer ran in the wrong database.'
        Assert-Deployment ($global:FullQryAuditDeploymentTestState.Events.IndexOf($databasePrep[0]) -lt $global:FullQryAuditDeploymentTestState.Events.IndexOf($producerRuns[0])) 'Producer ran before the destination database existed.'
        Assert-Deployment ($global:FullQryAuditDeploymentTestState.Events.IndexOf($producerRuns[0]) -lt $global:FullQryAuditDeploymentTestState.Events.IndexOf($consumerRuns[0])) 'Consumer ran before producer installation.'
    }
    if ($global:FullQryAuditDeploymentTestState.DomainScenario) {
        $members = @($global:FullQryAuditDeploymentTestState.Events | Where-Object Kind -eq 'GroupMember')
        Assert-Deployment ($members.Count -eq 1) 'Consumer was not assigned to the AD access group.'
        $expectedMember = if ($scenario -eq 'PrepareOnlyDomainGmsa') { 'SvcAudit$' } else { 'MOCK-CONSUMER$' }
        Assert-Deployment ($members[0].Member -eq $expectedMember) 'Incorrect AD member selected.'
    }
}
'PASS: preparation only, installation order/context, domain computer, gMSA, literal escaping, scoped options cleanup after success and preservation on preparation/installation failure (external calls simulated).'

Remove-Variable -Name FullQryAuditDeploymentTestState -Scope Global
