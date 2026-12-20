SELECT *
From
  (Select r0='Backup Database #Db# To Disk ''#BackupPath#\#Db#.Bak''') as Tmp
  Cross Apply (Select BackupPath=CONVERT(nvarchar(4000), SERVERPROPERTY('InstanceDefaultBackupPath'))) as BackupPath
  Cross Apply (Select r1=Replace(r0, '#Db#', Db_Name())) as r1
  Cross Apply (Select Sql=Replace(r1, '#BackupPath#', BackupPath)) as r2

Select *
From 
  (Select Sql='DBCC CHECKDB (''#Db#'') WITH TABLERESULTS, ALL_ERRORMSGS, NO_INFOMSGS') as Tmp
  Cross Apply (Select BackupPath=CONVERT(nvarchar(4000), SERVERPROPERTY('InstanceDefaultBackupPath'))) as BackupPath
  Cross Apply (Select r1=Replace(r0, '#Db#', Db_Name())) as r1
  Cross Apply (Select r1=Replace(r1, '#BackupPath#', BackupPath)) as r2
