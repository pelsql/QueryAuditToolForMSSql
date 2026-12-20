#Requires -Version 5.1
<#
.SYNOPSIS
  Prepare un groupe AD et un nouveau repertoire partage FullQryAudit.
.DESCRIPTION
  AD : cree le groupe de securite global si absent et ajoute un compte
  ordinateur ou un gMSA existant. A executer avec les droits AD delegues.
  Producer : cree un repertoire neuf, definit ses ACL NTFS, puis le partage.
  A executer localement sur chaque producteur, en mode administrateur.
  Aucun repertoire ni partage existant n'est modifie. Le parent doit exister.
  Sans -Apply, seules les verifications et l'affichage du plan sont effectues.
.PARAMETER Domain
  Nom DNS du domaine AD. Producteur et consommateur dans ce meme domaine.
.PARAMETER GroupName
  sAMAccountName du groupe AD de consommateurs.
.PARAMETER GroupOU
  DN du conteneur AD pour la creation du groupe (requis si groupe absent).
.PARAMETER ConsumerComputer
  Nom SAM du compte ordinateur existant, avec ou sans $ final.
.PARAMETER ConsumerGmsa
  Nom SAM du gMSA existant, avec ou sans $ final.
.PARAMETER SourcePath
  Chemin local NTFS du nouveau repertoire XEL; son parent doit exister.
.PARAMETER ShareName
  Nom du nouveau partage SMB, sans antislash.
.PARAMETER ProducerInstance
  Nom de l'instance productrice; MSSQLSERVER pour l'instance par defaut.
.PARAMETER ExtraAdmins
  Comptes administratifs facultatifs (FullControl NTFS et Full SMB).
.PARAMETER Apply
  Autorise les modifications. Sans ce parametre : simulation.
.EXAMPLE
  .\Set-FullQryAuditAccess.ps1 -Action AD -Domain client.local `
    -ConsumerComputer SRV-AUDIT -GroupOU 'OU=Groups,DC=client,DC=local' -Apply
.EXAMPLE
  .\Set-FullQryAuditAccess.ps1 -Action AD -Domain client.local `
    -ConsumerGmsa SvcFullQryAudit -GroupOU 'OU=Groups,DC=client,DC=local' -Apply
.EXAMPLE
  .\Set-FullQryAuditAccess.ps1 -Action Producer -Domain client.local `
    -SourcePath 'D:\_Tmp\FullQryAudit' -ShareName Sql2k19FullQryAudit `
    -ProducerInstance SQL2K19 -Apply
.NOTES
  Prerequis : module ActiveDirectory (RSAT), module SmbShare sur producteur,
  serveur membre du domaine, acces SMB autorise par la politique du client.
  Le gMSA doit deja exister et etre configure pour le service consommateur.
  Attendre la replication AD et le renouvellement des tickets/jetons avant test.
  En cas d'erreur apres creation du repertoire, inspecter le resultat : le
  script ne supprime rien automatiquement et refuse de modifier l'existant.
  Lancer la session XE seulement apres configuration du repertoire.
  Le SID par service SQL producteur est utilise pour les permissions locales.
  Les administrateurs peuvent devoir utiliser une console elevee (UAC).
  References : https://learn.microsoft.com/powershell/module/smbshare/new-smbshare
  https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/configure-windows-service-accounts-and-permissions
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][ValidateSet('AD','Producer')][string]$Action,
  [Parameter(Mandatory)][string]$Domain,
  [string]$GroupName = 'FullQryAuditConsumers',
  [string]$GroupOU,
  [string]$ConsumerComputer,
  [string]$ConsumerGmsa,
  [string]$SourcePath,
  [string]$ShareName,
  [string]$ProducerInstance,
  [string[]]$ExtraAdmins = @(),
  [switch]$Apply
)
$ErrorActionPreference = 'Stop'

# 1. Groupe Active Directory : verification commune aux deux actions.
Import-Module ActiveDirectory
$ADDomain = Get-ADDomain -Identity $Domain -Server $Domain
$DC = $ADDomain.PDCEmulator
try {
  $Group = Get-ADGroup -Identity $GroupName -Server $DC -Properties member
} catch [Microsoft.ActiveDirectory.Management.ADIdentityNotFoundException] {
  $Group = $null
}
if ($Group -and ($Group.GroupCategory -ne 'Security' -or $Group.GroupScope -ne 'Global')) {
  throw "Le groupe $GroupName doit etre un groupe de securite global."
}
if (-not $Apply) { Write-Host 'SIMULATION : aucune modification.' -ForegroundColor Yellow }

# 2. Administration AD : creer le groupe au besoin et ajouter le consommateur.
if ($Action -eq 'AD') {
  if ([bool]$ConsumerComputer -eq [bool]$ConsumerGmsa) {
    throw 'Indiquer exactement un de -ConsumerComputer ou -ConsumerGmsa.'
  }
  if ($ConsumerComputer) {
    $Member = Get-ADComputer -Identity ($ConsumerComputer.TrimEnd('$') + '$') -Server $DC
  } else {
    $Member = Get-ADServiceAccount -Identity ($ConsumerGmsa.TrimEnd('$') + '$') -Server $DC
    if ($Member.ObjectClass -ne 'msDS-GroupManagedServiceAccount') {
      throw 'Le compte specifie doit etre un gMSA.'
    }
  }
  if (-not $Member.Enabled) { throw 'Le compte consommateur est desactive.' }
  if (-not $Group) {
    Write-Warning "Groupe absent : $GroupName. Creation requise."
    if (-not $GroupOU) { throw 'Indiquer -GroupOU pour creer le groupe.' }
    if ($Apply) {
      New-ADGroup -Name $GroupName -SamAccountName $GroupName -GroupScope Global `
        -GroupCategory Security -Path $GroupOU -Server $DC `
        -Description 'FullQryAudit - consommateurs des traces XEL'
      $Group = Get-ADGroup -Identity $GroupName -Server $DC -Properties member
    }
  }
  if (-not $Group -or @($Group.member) -notcontains $Member.DistinguishedName) {
    Write-Host "Ajout : $($Member.SamAccountName) -> $GroupName"
    if ($Apply) {
      Add-ADGroupMember -Identity $Group.DistinguishedName -Members $Member -Server $DC
    }
  } else { Write-Host 'Le consommateur est deja membre du groupe.' }
  if ($Apply) {
    Get-ADGroupMember -Identity $GroupName -Server $DC |
      Format-Table Name, SamAccountName, ObjectClass -AutoSize
  }
  return
}

# 3. Producteur : verifier les prerequis avant toute creation.
if (-not $Group) {
  throw "Groupe $GroupName absent. Executer d'abord l'action AD."
}
if (-not $SourcePath -or -not $ShareName -or -not $ProducerInstance) {
  throw 'Indiquer -SourcePath, -ShareName et -ProducerInstance.'
}
$Principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'Executer PowerShell en mode administrateur.'
}
Import-Module SmbShare
if ($SourcePath -notmatch '^[A-Za-z]:\\' -or $ShareName -match '[\\/]' ) {
  throw 'Indiquer un chemin local absolu et un nom de partage simple.'
}
$SourcePath = [IO.Path]::GetFullPath($SourcePath).TrimEnd('\')
$Parent = Split-Path -Path $SourcePath -Parent
if (-not $Parent -or -not (Test-Path -LiteralPath $Parent -PathType Container)) {
  throw 'Le repertoire parent doit deja exister.'
}
if (Test-Path -LiteralPath $SourcePath) { throw "Repertoire deja existant : $SourcePath" }
if (Get-SmbShare | Where-Object Name -eq $ShareName) { throw "Partage deja existant : $ShareName" }
$ServiceName = if ($ProducerInstance -eq 'MSSQLSERVER') { 'MSSQLSERVER' } else { 'MSSQL$' + $ProducerInstance }
$null = Get-Service -Name $ServiceName
$Producer = 'NT SERVICE\' + $ServiceName
$GroupSid = [Security.Principal.SecurityIdentifier]::new($Group.SID.Value)
$GroupAccount = $GroupSid.Translate([Security.Principal.NTAccount]).Value
$GroupSidValue = $GroupSid.Value
$ProducerSid = [Security.Principal.NTAccount]::new($Producer).Translate(
  [Security.Principal.SecurityIdentifier])
$ProducerSidValue = $ProducerSid.Value
$AdminSid = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$AdminAccount = $AdminSid.Translate([Security.Principal.NTAccount]).Value

# 4. Construire les ACL voulues avant de creer le repertoire.
# Les SID universels rendent SYSTEM et Administrateurs independants de la langue.
$Acl = [Security.AccessControl.DirectorySecurity]::new()
$Acl.SetAccessRuleProtection($true, $false)
$Rules = [ordered]@{
  'S-1-5-18' = 'FullControl'
  'S-1-5-32-544' = 'FullControl'
  $ProducerSidValue = 'Modify'
  $GroupSidValue = 'Modify'
}
foreach ($Account in $ExtraAdmins) {
  $Sid = [Security.Principal.NTAccount]::new($Account).Translate([Security.Principal.SecurityIdentifier])
  if ($Sid.Value -eq $GroupSid.Value -or $Sid.Value -eq $ProducerSidValue) {
    throw 'Un consommateur ou producteur ne doit pas etre ajoute comme administrateur.'
  }
  $Rules[$Sid.Value] = 'FullControl'
}
foreach ($Account in $Rules.Keys) {
  $Sid = [Security.Principal.SecurityIdentifier]::new($Account)
  $Acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
    $Sid, $Rules[$Account], 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
}
$ShareAdmins = @($AdminAccount; foreach ($Account in $ExtraAdmins) {
  [Security.Principal.NTAccount]::new($Account).Translate([Security.Principal.SecurityIdentifier]).Translate([Security.Principal.NTAccount]).Value
}) | Sort-Object -Unique
Write-Host "Repertoire : $SourcePath | Partage : $ShareName | Groupe : $GroupAccount"
$Acl.Access | Format-Table IdentityReference, FileSystemRights, InheritanceFlags -AutoSize
if (-not $Apply) { return }

# 5. Creer le repertoire neuf, fixer ses ACL, puis publier le partage SMB.
# Le repertoire est vide et non partage avant l'application des ACL.
$null = New-Item -ItemType Directory -Path $SourcePath
# Conserver le proprietaire et ne remplacer que la DACL du nouveau dossier.
$NewAcl = Get-Acl -LiteralPath $SourcePath
$NewAcl.SetSecurityDescriptorSddlForm(
  $Acl.GetSecurityDescriptorSddlForm('Access'), 'Access')
Set-Acl -LiteralPath $SourcePath -AclObject $NewAcl
New-SmbShare -Name $ShareName -Path $SourcePath `
  -FullAccess $ShareAdmins -ChangeAccess $GroupAccount | Out-Null

# 6. Afficher les permissions finales pour verification administrative.
Write-Host "Partage : \\$env:COMPUTERNAME\$ShareName"
$FinalAcl = Get-Acl -LiteralPath $SourcePath
Write-Host "Heritage externe bloque : $($FinalAcl.AreAccessRulesProtected)"
$FinalAcl.Access | Format-Table IdentityReference, FileSystemRights, IsInherited -AutoSize
Get-SmbShareAccess -Name $ShareName | Format-Table AccountName, AccessControlType, AccessRight -AutoSize
