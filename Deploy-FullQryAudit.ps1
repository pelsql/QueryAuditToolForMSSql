#Requires -Version 5.1
<#
.SYNOPSIS
Prepare puis installe FullQryAudit sur un producteur et un consommateur distincts.
.DESCRIPTION
Les connexions SQL utilisent l'authentification Windows et Invoke-SqlQueries.psm1.
Les options ordinaires dans tempdb restent disponibles pour les essais manuels.
Elles sont conservees avec PrepareOnly ou en cas d'echec de l'installation.
Apres reussite des deux scripts SQL, seules les lignes du producteur concerne sont supprimees.
Les noms de base, partage et chemins derives ne sont pas des arguments a fournir.
Le repertoire fourni est la racine d'audit commune aux instances du producteur.
Chaque instance a son sous-repertoire FullQryAudit_<source normalisee>\XEL.
.PARAMETER PrepareOnly
Effectue toutes les preparations (options, repertoires, droits, partage et base),
puis arrete et recree la definition XE sans la demarrer immediatement (STARTUP_STATE=ON).
N'installe ni login/trigger producteur ni schema consommateur. Ce n'est pas une simulation.
.EXAMPLE
.\Deploy-FullQryAudit.ps1 -SourceServer 'SQL01\ADM' -ConsumerServer 'SQL-AUDIT\ADM' `
  -AuditDirectory 'D:\Audit' -EmailForAlert 'dba@example.com' `
  -mailServer_name 'smtp.example.com' -RetentionPeriodDays 120 `
  -MaxSpaceInGB_ForExEventSessTargetFiles 70 -PrepareOnly
.NOTES
Le deploiement requiert sysadmin SQL sur les deux instances et administration
Windows du producteur. L'administration AD peut etre deleguee separement.
Entre machines, un domaine commun et le module ActiveDirectory sur le poste
d'execution sont requis. Le groupe FullQryAuditConsumers est cree si necessaire.
Les comptes gMSA doivent deja exister et etre configures pour SQL Server.
La tache Agent reste desactivee dans la copie SQL de revision actuelle.
Aucun redemarrage de service SQL n'est effectue; l'actualisation des appartenances
AD/tickets et le test SMB entre machines restent a verifier avant consommation.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SourceServer,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConsumerServer,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$AuditDirectory,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$EmailForAlert,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$mailServer_name,
    [ValidateRange(1, 36500)][int]$RetentionPeriodDays = 120,
    [ValidateRange(1, 1000000)][int]$MaxSpaceInGB_ForExEventSessTargetFiles = 70,
    [switch]$PrepareOnly,
    [switch]$ExpressConsumerOnly
)
$ErrorActionPreference = 'Stop'

function ConvertTo-SqlLiteral([string]$Value) {
    return "N'" + $Value.Replace("'", "''") + "'"
}
function ConvertTo-SqlIdentifier([string]$Value) {
    if ($Value.Length -gt 128) { throw 'Identifiant SQL trop long.' }
    return '[' + $Value.Replace(']', ']]') + ']'
}
function Invoke-DeploymentSql {
    param([string]$Instance, [string]$Database = 'master', [string]$Query)
    # Le module utilise les CRLF pour separer les lots GO.
    $normalizedQuery = $Query -replace '\r?\n', "`r`n"
    Invoke-SqlQueries -ServerInstance $Instance -Database $Database `
        -Queries $normalizedQuery -ThrowExceptionOnError -ErrorAction Stop `
        -Verbose:($VerbosePreference -eq 'Continue')
}
function Get-InstanceIdentity([string]$Instance) {
    $rows = @(Invoke-DeploymentSql -Instance $Instance -Query @'
SELECT sourceServer = CONVERT(sysname, SERVERPROPERTY('ServerName')),
       machineName = CONVERT(sysname, SERVERPROPERTY('MachineName')),
       physicalMachineName = CONVERT(sysname, SERVERPROPERTY('ComputerNamePhysicalNetBIOS'));
'@)
    if ($rows.Count -ne 1 -or -not $rows[0].sourceServer -or -not $rows[0].machineName) {
        throw "Impossible de determiner l'identite de $Instance."
    }
    return $rows[0]
}
function Get-EngineServiceAccount([string]$Instance) {
    $rows = @(Invoke-DeploymentSql -Instance $Instance -Query @'
SELECT service_account
FROM sys.dm_server_services
WHERE process_id = CONVERT(int, SERVERPROPERTY('ProcessID'));
'@)
    if ($rows.Count -ne 1 -or -not $rows[0].service_account) {
        throw "Compte du moteur SQL introuvable sur $Instance."
    }
    return [string]$rows[0].service_account
}
function Invoke-DeploymentHost {
    param([string]$HostName, [scriptblock]$ScriptBlock, [object[]]$Arguments = @())
    $localName = $env:COMPUTERNAME
    if ($localName -and ($HostName -eq $localName -or $HostName -eq 'localhost' -or $HostName -eq '.')) {
        & $ScriptBlock @Arguments
    } else {
        Invoke-Command -ComputerName $HostName -ScriptBlock $ScriptBlock -ArgumentList $Arguments -ErrorAction Stop
    }
}

Import-Module (Join-Path $PSScriptRoot 'Invoke-SqlQueries.psm1') -Force
$producerScriptPath = Join-Path $PSScriptRoot 'QueryAuditToolForMSSql.Producer.sql'
$consumerScriptPath = Join-Path $PSScriptRoot 'QueryAuditToolForMSSql.Consumer.sql'
foreach ($scriptPath in @($producerScriptPath, $consumerScriptPath)) {
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw "Script absent : $scriptPath" }
}
if ($AuditDirectory -notmatch '^[A-Za-z]:\\' -or $AuditDirectory -match '[\r\n]') {
    throw 'AuditDirectory doit etre un repertoire local absolu du producteur, par exemple D:\Audit.'
}
$AuditDirectory = [IO.Path]::GetFullPath($AuditDirectory).TrimEnd('\')
if ($AuditDirectory.Length -eq 2) { $AuditDirectory += '\' }
if ($EmailForAlert.Length -gt 128 -or $mailServer_name.Length -gt 128) {
    throw 'Les valeurs de messagerie doivent tenir dans les champs actuels de 128 caracteres.'
}

Write-Host '1. Connexion et preparation des options producteur.'
$producer = Get-InstanceIdentity $SourceServer
$sourceKey = ([string]$producer.sourceServer).Replace('\', '_').Replace('/', '_')
$databaseName = 'FullQryAudit_' + $sourceKey
$shareName = $databaseName
if ($shareName.Length -gt 80 -or $shareName -match '[<>:"/\\|?*]') {
    throw 'Le nom derive du producteur ne convient pas a un partage SMB (80 caracteres maximum).'
}
$producerAuditDirectory = $AuditDirectory.TrimEnd('\') + '\' + $databaseName
$xelDirectory = $producerAuditDirectory + '\XEL'
if ($xelDirectory.Length -gt 240) { throw 'Chemin XEL trop long.' }
$uncPath = '\\' + $producer.machineName + '\' + $shareName
$sourceLiteral = ConvertTo-SqlLiteral $producer.sourceServer
$auditLiteral = ConvertTo-SqlLiteral $AuditDirectory
$xelLiteral = ConvertTo-SqlLiteral $xelDirectory
$shareLiteral = ConvertTo-SqlLiteral $shareName
$uncLiteral = ConvertTo-SqlLiteral $uncPath
$databaseLiteral = ConvertTo-SqlLiteral $databaseName
$databaseIdentifier = ConvertTo-SqlIdentifier $databaseName

if ($ExpressConsumerOnly) {
    if ($PrepareOnly) { throw 'ExpressConsumerOnly installe directement la base.' }
    if ($producer.machineName -ne $env:COMPUTERNAME -or (Get-InstanceIdentity $ConsumerServer).machineName -ne $env:COMPUTERNAME) {
        throw 'Ce mode de test exige deux instances locales.'
    }
    $check = Invoke-DeploymentSql -Instance $ConsumerServer -Query "SELECT editionCode = CONVERT(int, SERVERPROPERTY('EngineEdition')), existingDb = ISNULL(DB_ID($databaseLiteral),0)"
    if ($check.editionCode -ne 4 -or $check.existingDb -ne 0) { throw 'Instance Express et nouvelle base requises.' }
    if (-not (Get-SmbShare -Name $shareName -ErrorAction SilentlyContinue | Where-Object Path -eq $xelDirectory)) {
        throw 'Partage XEL local existant requis.'
    }
} else {
$producerOptionsSql = @"
IF OBJECT_ID(N'tempdb.dbo.ProducerOptions', N'U') IS NULL
BEGIN
    CREATE TABLE tempdb.dbo.ProducerOptions (
        sourceServer sysname NOT NULL DEFAULT (CONVERT(sysname, SERVERPROPERTY('ServerName'))) PRIMARY KEY,
        AuditDirectory nvarchar(260) NOT NULL,
        XelDirectory nvarchar(260) NOT NULL,
        ShareName sysname NOT NULL,
        UNCPath nvarchar(260) NOT NULL,
        MaxSpaceInGB_ForExEventSessTargetFiles int NOT NULL,
        DeploymentName sysname NOT NULL DEFAULT (N'FullQryAudit'),
        ProducerServiceAccount nvarchar(256) NULL,
        ConsumerNetworkAccount nvarchar(256) NULL,
        PreparedAt datetime2(7) NOT NULL DEFAULT (SYSDATETIME())
    );
END;
UPDATE tempdb.dbo.ProducerOptions
SET AuditDirectory = $auditLiteral, XelDirectory = $xelLiteral,
    ShareName = $shareLiteral, UNCPath = $uncLiteral,
    MaxSpaceInGB_ForExEventSessTargetFiles = $MaxSpaceInGB_ForExEventSessTargetFiles,
    PreparedAt = SYSDATETIME()
WHERE sourceServer = $sourceLiteral;
IF @@ROWCOUNT = 0
    INSERT tempdb.dbo.ProducerOptions
        (sourceServer, AuditDirectory, XelDirectory, ShareName, UNCPath, MaxSpaceInGB_ForExEventSessTargetFiles)
    VALUES ($sourceLiteral, $auditLiteral, $xelLiteral, $shareLiteral, $uncLiteral, $MaxSpaceInGB_ForExEventSessTargetFiles);
"@
$null = Invoke-DeploymentSql -Instance $SourceServer -Query $producerOptionsSql
}

Write-Host '2. Connexion et preparation des options consommateur dans tempdb.'
$consumer = Get-InstanceIdentity $ConsumerServer
$consumerOptionsSql = @"
IF OBJECT_ID(N'tempdb.dbo.ConsumerOptions', N'U') IS NULL
BEGIN
    CREATE TABLE tempdb.dbo.ConsumerOptions (
        sourceServer sysname NOT NULL PRIMARY KEY,
        ConsumerDatabase sysname NOT NULL UNIQUE,
        UNCPath nvarchar(260) NOT NULL,
        EmailForAlert nvarchar(128) NOT NULL,
        mailServer_name sysname NOT NULL,
        RetentionPeriodDays int NOT NULL,
        ConsumerServiceAccount nvarchar(256) NULL,
        PreparedAt datetime2(7) NOT NULL DEFAULT (SYSDATETIME())
    );
END;
UPDATE tempdb.dbo.ConsumerOptions
SET ConsumerDatabase = $databaseLiteral, UNCPath = $uncLiteral,
    EmailForAlert = $(ConvertTo-SqlLiteral $EmailForAlert),
    mailServer_name = $(ConvertTo-SqlLiteral $mailServer_name),
    RetentionPeriodDays = $RetentionPeriodDays, PreparedAt = SYSDATETIME()
WHERE sourceServer = $sourceLiteral;
IF @@ROWCOUNT = 0
    INSERT tempdb.dbo.ConsumerOptions
        (sourceServer, ConsumerDatabase, UNCPath, EmailForAlert, mailServer_name, RetentionPeriodDays)
    VALUES ($sourceLiteral, $databaseLiteral, $uncLiteral,
        $(ConvertTo-SqlLiteral $EmailForAlert), $(ConvertTo-SqlLiteral $mailServer_name), $RetentionPeriodDays);
"@
$null = Invoke-DeploymentSql -Instance $ConsumerServer -Query $consumerOptionsSql

Write-Host '3. Creation de la racine d''audit, du repertoire de l''instance puis de XEL.'
$null = Invoke-DeploymentHost -HostName $producer.machineName -Arguments @($AuditDirectory, $xelDirectory, $shareName) -ScriptBlock {
    # FullQryAudit:create-directories
    param($auditPath, $xelPath, $expectedShare)
    $ErrorActionPreference = 'Stop'
    $existingShares = @(Get-SmbShare -ErrorAction Stop | Where-Object { $_.Path -and $_.Path.TrimEnd('\') -eq $xelPath })
    if ($existingShares | Where-Object { $_.Name -ne $expectedShare }) {
        throw 'Ce repertoire XEL est deja partage sous un autre nom; utiliser un repertoire propre au producteur.'
    }
    if ((Test-Path -LiteralPath $xelPath -PathType Container) -and -not $existingShares.Count -and
        (Get-ChildItem -LiteralPath $xelPath -Force | Select-Object -First 1)) {
        throw 'Le repertoire XEL existant est non vide et son partage attendu est absent; verifier son origine avant de modifier ses droits.'
    }
    if (-not (Test-Path -LiteralPath $auditPath)) { $null = New-Item -ItemType Directory -Path $auditPath }
    if (-not (Test-Path -LiteralPath $auditPath -PathType Container)) { throw 'Le parent d''audit n''est pas un repertoire.' }
    $instancePath = Split-Path -Parent $xelPath
    if (-not (Test-Path -LiteralPath $instancePath)) { $null = New-Item -ItemType Directory -Path $instancePath }
    if (-not (Test-Path -LiteralPath $instancePath -PathType Container)) { throw 'Le chemin d''audit de l''instance n''est pas un repertoire.' }
    if (-not (Test-Path -LiteralPath $xelPath)) { $null = New-Item -ItemType Directory -Path $xelPath }
    if (-not (Test-Path -LiteralPath $xelPath -PathType Container)) { throw 'XEL n''est pas un repertoire.' }
}

Write-Host '4. Decouverte du compte du moteur SQL producteur.'
$producerAccount = Get-EngineServiceAccount $SourceServer
Write-Host "   $producerAccount"
Write-Host '5. Decouverte du compte du moteur SQL consommateur.'
$consumerAccount = Get-EngineServiceAccount $ConsumerServer
Write-Host "   $consumerAccount"

$hostInformation = {
    # FullQryAudit:discover-host
    $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
    [pscustomobject]@{ Name = $computer.Name; Domain = $computer.Domain; PartOfDomain = $computer.PartOfDomain }
}
$producerHost = Invoke-DeploymentHost -HostName $producer.machineName -ScriptBlock $hostInformation
$consumerHost = Invoke-DeploymentHost -HostName $consumer.machineName -ScriptBlock $hostInformation
$sameMachine = $producerHost.Name -eq $consumerHost.Name
$accessPrincipal = $null
$consumerNetworkAccount = $consumerAccount

Write-Host '6. Preparation des identites, droits NTFS et partage SMB.'
if ($sameMachine) {
    # Les tests avec deux instances locales peuvent autoriser directement le SID du service.
    $accessPrincipal = $consumerAccount
} else {
    if (-not $producerHost.PartOfDomain -or -not $consumerHost.PartOfDomain -or $producerHost.Domain -ne $consumerHost.Domain) {
        throw 'Cette version du deploiement entre machines requiert un domaine AD commun.'
    }
    Import-Module ActiveDirectory -ErrorAction Stop
    $domain = Get-ADDomain -Identity $producerHost.Domain -ErrorAction Stop
    $groupName = 'FullQryAuditConsumers'
    $group = Get-ADGroup -Filter "SamAccountName -eq '$groupName'" -Server $domain.DNSRoot -ErrorAction Stop
    if (-not $group) {
        $group = New-ADGroup -Name $groupName -SamAccountName $groupName -GroupCategory Security `
            -GroupScope Global -Path $domain.UsersContainer -Server $domain.DNSRoot -PassThru -ErrorAction Stop
    }
    if ($group.GroupCategory -ne 'Security' -or $group.GroupScope -ne 'Global') {
        throw 'Le groupe FullQryAuditConsumers doit etre un groupe de securite global.'
    }
    if ($consumerAccount -match '^NT SERVICE\\' -or $consumerAccount -match '^(LocalSystem|NT AUTHORITY\\SYSTEM|NT AUTHORITY\\NETWORK SERVICE)$') {
        $member = Get-ADComputer -Identity ($consumerHost.Name + '$') -Server $domain.DNSRoot -ErrorAction Stop
        $consumerNetworkAccount = $domain.NetBIOSName + '\' + $member.SamAccountName
    } elseif ($consumerAccount -match '^NT AUTHORITY\\|^\.\\|^LocalService$') {
        throw 'Le compte consommateur ne fournit pas une identite de domaine adaptee a SMB.'
    } else {
        $accountParts = $consumerAccount.Split('\', 2)
        if ($accountParts.Count -ne 2 -or $accountParts[0] -notin @($domain.NetBIOSName, $domain.DNSRoot)) {
            throw 'Le compte consommateur doit appartenir au domaine commun (DOMAINE\compte).'
        }
        $accountName = $accountParts[1]
        $member = Get-ADObject -Filter { sAMAccountName -eq $accountName } -Server $domain.DNSRoot -ErrorAction Stop
        if (@($member).Count -ne 1) { throw 'Impossible de resoudre le compte de domaine consommateur.' }
    }
    $members = @(Get-ADGroupMember -Identity $group -Server $domain.DNSRoot -ErrorAction Stop)
    if ($member.DistinguishedName -notin $members.DistinguishedName) {
        Add-ADGroupMember -Identity $group -Members $member -Server $domain.DNSRoot -ErrorAction Stop
    }
    $accessPrincipal = $domain.NetBIOSName + '\' + $groupName
}

$null = Invoke-DeploymentHost -HostName $producer.machineName `
    -Arguments @($xelDirectory, $shareName, $producerAccount, $accessPrincipal, [bool]$ExpressConsumerOnly) -ScriptBlock {
    # FullQryAudit:set-access
    param($xelPath, $share, $producerIdentity, $consumerIdentity, $addConsumer)
    $ErrorActionPreference = 'Stop'
    $currentPrincipal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'La preparation du repertoire exige des droits administrateur Windows sur le producteur.'
    }
    $existing = Get-SmbShare -Name $share -ErrorAction SilentlyContinue
    if ($existing -and $existing.Path.TrimEnd('\') -ne $xelPath) {
        throw 'Le partage calcule existe deja avec un autre chemin.'
    }
    function Resolve-AccessSid([string]$account) {
        if ($account -eq 'LocalSystem') { return [Security.Principal.SecurityIdentifier]::new('S-1-5-18') }
        return [Security.Principal.NTAccount]::new($account).Translate([Security.Principal.SecurityIdentifier])
    }
    $producerSid = Resolve-AccessSid $producerIdentity
    $consumerSid = Resolve-AccessSid $consumerIdentity
    $admins = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value
    $consumerName = $consumerSid.Translate([Security.Principal.NTAccount]).Value
    if ($addConsumer) {
        # Conserver les droits du premier consommateur pendant les essais.
        if (!$existing) { throw 'Partage XEL absent.' }
        $currentAcl = Get-Acl -LiteralPath $xelPath
        $currentAcl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
            $consumerSid, 'Modify', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
        Set-Acl -LiteralPath $xelPath -AclObject $currentAcl
        Grant-SmbShareAccess -Name $share -AccountName $consumerName -AccessRight Change -Force | Out-Null
        return
    }
    if ($existing) {
        $unexpected = @(Get-SmbShareAccess -Name $share | Where-Object {
            $_.AccountName -notin @($admins, $consumerName) -or $_.AccessControlType -ne 'Allow'
        })
        if ($unexpected.Count) { throw 'Le partage existant comporte des droits supplementaires a revoir.' }
    }
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $rights = @{}
    $rights[$producerSid.Value] = 'Modify'
    $rights[$consumerSid.Value] = 'Modify'
    $rights['S-1-5-18'] = 'FullControl'
    $rights['S-1-5-32-544'] = 'FullControl'
    foreach ($sidText in $rights.Keys) {
        $sid = [Security.Principal.SecurityIdentifier]::new($sidText)
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
            $sid, $rights[$sidText], 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
    }
    # Le dossier dedie est seul modifie. Pas de modification recursive des autres donnees.
    $currentAcl = Get-Acl -LiteralPath $xelPath
    $currentAcl.SetSecurityDescriptorSddlForm($acl.GetSecurityDescriptorSddlForm('Access'), 'Access')
    Set-Acl -LiteralPath $xelPath -AclObject $currentAcl
    if (-not $existing) {
        New-SmbShare -Name $share -Path $xelPath -FullAccess $admins -ChangeAccess $consumerName | Out-Null
    } else {
        Grant-SmbShareAccess -Name $share -AccountName $admins -AccessRight Full -Force | Out-Null
        Grant-SmbShareAccess -Name $share -AccountName $consumerName -AccessRight Change -Force | Out-Null
    }
    Get-SmbShareAccess -Name $share | Format-Table AccountName, AccessRight, AccessControlType -AutoSize | Out-Host
}
if (!$ExpressConsumerOnly) {
$null = Invoke-DeploymentSql -Instance $SourceServer -Query @"
UPDATE tempdb.dbo.ProducerOptions
SET ProducerServiceAccount = $(ConvertTo-SqlLiteral $producerAccount),
    ConsumerNetworkAccount = $(ConvertTo-SqlLiteral $consumerNetworkAccount)
WHERE sourceServer = $sourceLiteral;
"@
}
$null = Invoke-DeploymentSql -Instance $ConsumerServer -Query @"
UPDATE tempdb.dbo.ConsumerOptions
SET ConsumerServiceAccount = $(ConvertTo-SqlLiteral $consumerAccount)
WHERE sourceServer = $sourceLiteral;
"@

Write-Host "7. Preparation de la base consommatrice $databaseName."
$existingDatabaseAction = if ($ExpressConsumerOnly) { "ELSE THROW 50001, 'Base Express deja existante.', 1;" } else { '' }
$null = Invoke-DeploymentSql -Instance $ConsumerServer -Query @"
IF DB_ID($databaseLiteral) IS NULL
BEGIN
    CREATE DATABASE $databaseIdentifier;
    ALTER DATABASE $databaseIdentifier SET RECOVERY FULL;
    ALTER DATABASE $databaseIdentifier MODIFY FILE
        (NAME = $databaseLiteral, SIZE = 100MB, MAXSIZE = UNLIMITED, FILEGROWTH = 100MB);
    ALTER DATABASE $databaseIdentifier MODIFY FILE
        (NAME = $(ConvertTo-SqlLiteral ($databaseName + '_log')), SIZE = 100MB, MAXSIZE = UNLIMITED, FILEGROWTH = 100MB);
END
$existingDatabaseAction
"@

if ($ExpressConsumerOnly) {
    $null = Invoke-SqlQueries -ServerInstance $ConsumerServer -Database $databaseName `
        -InputFile $consumerScriptPath -ThrowExceptionOnError -ErrorAction Stop
    $null = Invoke-DeploymentSql -Instance $ConsumerServer -Query "DELETE FROM tempdb.dbo.ConsumerOptions WHERE sourceServer = $sourceLiteral"
} elseif ($PrepareOnly) {
    Write-Host '8. Recreation de la definition XE sur le producteur, sans demarrage.'
    # Reutiliser les blocs XE du producteur : une seule definition pour les deux modes.
    $producerSql = Get-Content -LiteralPath $producerScriptPath -Raw
    $xeBlocks = foreach ($section in @('DEFINITION', 'APPLY')) {
        $pattern = '(?ms)^-- BEGIN XE ' + $section + '\r?\n(.*?)^-- END XE ' + $section + '\r?$'
        $matchesForSection = [regex]::Matches($producerSql, $pattern)
        if ($matchesForSection.Count -ne 1) { throw "Bloc XE $section absent ou ambigu dans $producerScriptPath." }
        $matchesForSection[0].Groups[1].Value
    }
    $prepareXeSql = "CREATE TABLE #PrepareXEOnly (Enabled bit NULL);
GO
" + ($xeBlocks -join "
") + "
DROP TABLE #PrepareXEOnly;"
    $null = Invoke-DeploymentSql -Instance $SourceServer -Database master -Query $prepareXeSql
    Write-Host 'Preparation terminee : FullQryAudit redefinie et arretee; fichiers XEL conserves.'
    Write-Host "Producteur manuel : $producerScriptPath sur $SourceServer, base master."
    Write-Host "Consommateur manuel : $consumerScriptPath sur $ConsumerServer, base $databaseName."
} else {
    Write-Host '8. Execution du script SQL producteur.'
    $null = Invoke-SqlQueries -ServerInstance $SourceServer -Database master `
        -InputFile $producerScriptPath -ThrowExceptionOnError -ErrorAction Stop `
        -Verbose:($VerbosePreference -eq 'Continue')
    Write-Host '9. Execution du script SQL consommateur dans sa base.'
    $null = Invoke-SqlQueries -ServerInstance $ConsumerServer -Database $databaseName `
        -InputFile $consumerScriptPath -ThrowExceptionOnError -ErrorAction Stop `
        -Verbose:($VerbosePreference -eq 'Continue')

    # Nettoyer uniquement apres la reussite des deux installations, jamais dans un finally.
    Write-Host '10. Suppression des options du producteur installe.'
    $null = Invoke-DeploymentSql -Instance $SourceServer -Query @"
DELETE FROM tempdb.dbo.ProducerOptions
WHERE sourceServer = $sourceLiteral;
"@
    $null = Invoke-DeploymentSql -Instance $ConsumerServer -Query @"
DELETE FROM tempdb.dbo.ConsumerOptions
WHERE sourceServer = $sourceLiteral;
"@
}
[pscustomobject]@{
    SourceServer = $producer.sourceServer
    ConsumerServer = $consumer.sourceServer
    ConsumerDatabase = $databaseName
    XelDirectory = $xelDirectory
    UNCPath = $uncPath
    ProducerOptions = 'tempdb.dbo.ProducerOptions'
    ConsumerOptions = 'tempdb.dbo.ConsumerOptions'
    PrepareOnly = [bool]$PrepareOnly
    InstallationScriptsExecuted = -not [bool]$PrepareOnly
    XeDefinitionPrepared = !$ExpressConsumerOnly
    XeCaptureStarted = !$PrepareOnly -and !$ExpressConsumerOnly
}
