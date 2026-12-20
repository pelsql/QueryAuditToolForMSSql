/*
Consumer installation - split from QueryAuditToolForMSSql.sql on 2026-12-01.
Run on the SQL Server Standard CONSUMER, once per audited producer/database.
Scope: configuration, tables, consumer modules, Mail and Agent in the current database.
Fresh schema installation by default; #DropSchema enables destructive recreation for tests.
Cleanup of previous modules and Agent jobs is retained. No schema upgrade is performed.
Use the companion producer script to install the capture on the audited instance.

PowerShell creates the destination database and selects it on the connection before
running this file. This script neither creates a database nor changes database context.
Deploy-FullQryAudit.ps1 prepares parameters in tempdb.dbo.ConsumerOptions.
Select the destination database and execute this file for a manual installation.
RootAboveDir is temporarily retained as a configuration column name, but now means
the COMPLETE UNC directory containing this producer's XEL files (ending in \).
The fixed producer trace/file prefix remains FullQryAudit, independent of DB_NAME().

No producer session/trigger is started, stopped or queried from the consumer.
The consumer deletes XEL files outside the transaction when a committed checkpoint
has a known successor. Cleanup also runs when the procedure is started manually.
The Agent job is created DISABLED and is not started by this review version.
Run all GO batches on the same connection. Directory/share security is separate.
*/
/*
FullQryAudit Version 3.0.0 Repository https://github.com/pelsql/QueryAuditToolForMSSql
FullQryAudit audits SQL queries and stores the results in SQL Server.
Author: Maurice Pelchat
License: BSD-3 https://github.com/pelsql/QueryAuditToolForMSSql/blob/main/LICENSE
See the license for the limitations of liability.
*/
-- Reject system databases before creating any object, including temporary test flags.
-- Severity 21 WITH LOG requires sysadmin or ALTER TRACE and terminates this connection.
IF DB_NAME() IN (N'master', N'model', N'msdb', N'tempdb')
    RAISERROR(N'Select the prepared audit database; installation in a system database is forbidden.', 21, 1) WITH LOG;
GO

-- Test reset is opt-in. Create this flag only in a dedicated test session.
-- Its presence drops processing tables and SeqImport before recreating them; ConfigMemory is preserved.
-- IF OBJECT_ID(N'tempdb..#DropSchema', N'U') IS NULL
--   CREATE TABLE #DropSchema (Enabled bit NULL);
-- Before reusing the session for a normal installation: DROP TABLE IF EXISTS #DropSchema;

-- Fatal prerequisite failure: terminate the connection so later GO batches cannot create objects.
IF OBJECT_ID(N'tempdb.dbo.ConsumerOptions', N'U') IS NULL
    RAISERROR(N'Prepare tempdb.dbo.ConsumerOptions before running this script.', 21, 1) WITH LOG;
GO

DROP TABLE IF EXISTS #ConsumerOptions;
SELECT sourceServer, ConsumerDatabase, UNCPath, EmailForAlert, mailServer_name, RetentionPeriodDays
INTO #ConsumerOptions
FROM tempdb.dbo.ConsumerOptions
WHERE ConsumerDatabase = DB_NAME();

IF EXISTS (SELECT * FROM #ConsumerOptions
           WHERE RetentionPeriodDays <= 0 OR NULLIF(UNCPath, N'') IS NULL
              OR NULLIF(EmailForAlert, N'') IS NULL OR NULLIF(mailServer_name, N'') IS NULL)
    RAISERROR(N'Invalid UNC path, mail settings or retention in ConsumerOptions.', 21, 1) WITH LOG;

-- Require a prepared destination database, not merely a non-system database.
-- Keep the DB_NAME() filter above: several producers can have options on this consumer.
-- NOT EXISTS also rejects an empty snapshot when the selected database has no options.
IF NOT EXISTS (SELECT * FROM #ConsumerOptions WHERE ConsumerDatabase = DB_NAME())
    RAISERROR(N'Select an audit database listed in tempdb.dbo.ConsumerOptions.ConsumerDatabase before running the consumer installation.', 21, 1) WITH LOG;

IF (SELECT COUNT(*) FROM #ConsumerOptions) <> 1
    RAISERROR(N'Exactly one consumer options row must match the current database.', 21, 1) WITH LOG;

-- Persist runtime settings in this database; consumption does not depend on tempdb options.
-- Preserve existing configuration even when #DropSchema enables a test reset.
IF OBJECT_ID(N'dbo.ConfigMemory', N'U') IS NULL
BEGIN
SELECT RootAboveDir = CONVERT(nvarchar(260), UNCPath + N'\'),
       EMailForAlert = CONVERT(nvarchar(128), EmailForAlert),
       mailserver_name = CONVERT(sysname, mailServer_name),
       SmtpPort = CONVERT(int, 25), enable_ssl = CONVERT(int, 0),
       EmailUsername = CONVERT(sysname, NULL), EmailPassword = CONVERT(sysname, NULL),
       RetentionPeriodDays
INTO dbo.ConfigMemory
FROM #ConsumerOptions;
END;
DROP TABLE #ConsumerOptions;

-- Keep the version available across batches until dbo.Version is created.
Drop table if exists #version; Select Version='3.0.0' into #version
GO
-- Replace the specified tag in a SQL template and convert double quotes to single quotes.
-- This convention keeps quoted values readable inside dynamic SQL.
Create Or Alter Function dbo.TemplateReplace(@tmp nvarchar(max), @Tag nvarchar(max), @Val nvarchar(max))
Returns Nvarchar(max)
as
Begin
  Return(Select rep=REPLACE(Replace(@tmp, '"', ''''), @Tag, @Val))
End
GO
-- Expose the installed version and its display message through dbo.Version.
Declare @Sql Nvarchar(max)
Select @Sql = dbo.TemplateReplace(t, '#version#', t.version)
From
  (
  Select
    version
  , t='
Create or Alter View Dbo.Version
as
(
Select Version, MsgVersion
From
  (select version="#version#") as Version
  Cross Apply (Select MsgVersion = "Version #Version# installed") as MsgShow
)
'
  from #version
  ) as t
Print @Sql
Exec (@Sql)
Go
--------------------------------------------------------------------------------------
-- Combine persisted settings with names and paths derived for this deployment.
--------------------------------------------------------------------------------------
Create Or Alter View Dbo.EnumsAndOptions
as
Select
    Ec.RetentionPeriodDays, EC.RootAboveDir, Dir, EC.DeploymentName,
    RepFichTrc, PathReadFileTargetPrm, RepFich, MatchFichTrc,
    EC.EMailForAlert, EC.mailserver_name, EC.SmtpPort, EC.enable_ssl,
    EC.EmailUserName, EC.EmailPassword, EC.ErrMsgTemplate,
    GenericLostFileMsg = LostFileMsgPrefix + ' see table dbo.ProcessAuditLog'
From
(
    Select
        DeploymentName = DB_NAME(), CM.RootAboveDir,
        CM.EMailForAlert, CM.mailserver_name, CM.SmtpPort, CM.enable_ssl,
        CM.EmailUsername, CM.EmailPassword, CM.RetentionPeriodDays,
        LostFileMsgPrefix = 'Lost audit file: #evFileName# Created at #createTimeStr#',
        ErrMsgTemplate =
'----------------------------------------------------------------------------------------------
 -- Msg: #ErrMessage#
 -- Error: #ErrNumber# Severity: #ErrSeverity# State: #ErrState##atPos#
 ----------------------------------------------------------------------------------------------'
    From dbo.ConfigMemory as CM
) as EC
-- The source file prefix is independent of the consumer database/job name.
CROSS APPLY (SELECT Dir = N'FullQryAudit') AS Dir
CROSS APPLY (SELECT RepFich = LEFT(RootAboveDir, LEN(RootAboveDir) - 1)) AS RepFich
CROSS APPLY (SELECT RepFichTrc = RootAboveDir) AS RepFichTrc
CROSS APPLY (SELECT MatchFichTrc = N'FullQryAudit*.xel') AS MatchFichTrc
CROSS APPLY (SELECT PathReadFileTargetPrm = RepFichTrc + MatchFichTrc) AS PathReadFileTargetPrm
-- select * from Dbo.EnumsAndOptions
GO
-- Validate the COMPLETE UNC directory in the consumer service context.
IF NOT EXISTS (
    SELECT * FROM dbo.EnumsAndOptions AS E
    CROSS APPLY sys.dm_os_file_exists(E.RepFich) AS F
    WHERE F.file_is_a_directory = 1
)
    THROW 50004, 'The producer UNC XEL directory does not exist or is inaccessible to the consumer.', 1;
GO
--------------------------------------------------------------------------------------------
-- Remove the existing job before replacing its modules.
--------------------------------------------------------------------------------------------
DECLARE @ReturnCode INT = 0
DECLARE @jobId BINARY(16)
Declare @DeploymentName sysName
Declare @AutoStartSchedule sysname = DB_NAME() + N'AutoStart'
Declare @AutoRestartSchedule sysname = DB_NAME() + N'AutoRestart'
Select @DeploymentName = DeploymentName From dbo.EnumsAndOptions
Select @jobId = job_id From msdb.dbo.sysjobs where name = @DeploymentName

If @jobId IS NOT NULL
Begin
  EXEC @ReturnCode =  msdb.dbo.sp_delete_job @job_name = @DeploymentName
  IF (@ReturnCode <> 0) Raiserror ('Return code of %d from msdb.dbo.sp_delete_job ', 11, 1, @returnCode)

  If exists (Select * From msdb.dbo.sysjobschedules where job_id = @jobId)
  Begin
    EXEC msdb.dbo.sp_detach_schedule @job_Name = @DeploymentName, @schedule_name = @AutoRestartSchedule;
    Exec @ReturnCode =  msdb.dbo.sp_delete_schedule @schedule_name = @AutoStartSchedule
    IF (@ReturnCode <> 0) Raiserror ('Return code of %d from msdb.dbo.sp_delete_schedule ', 11, 1, @returnCode)
  End
End
GO
-- Remove previous modules in this dedicated database before recreating them.
-- Keep EnumsAndOptions, TemplateReplace and Version, which the installer already uses.
Declare @Sql nvarchar(max) = ''
Select @Sql=@Sql+Sql
From
  Sys.Objects As Ob
  JOIN
  (
  Values ('%Procedure%', 'Procedure')  , ('%Function', 'Function')  , ('%View%', 'View')  , ('%Trigger%', 'Trigger')
  ) as T(Islike, ObjTyp)
  ON Ob.Type_Desc Like T.IsLike
  CROSS JOIN (Select Dot='.', CrLf=Nchar(13)+nchar(10)) as const
  CROSS APPLY (Select QName=QUOTENAME(Object_schema_Name(object_id))+'.'+Quotename(name)) as QName
  CROSS APPLY (Select Sql='Drop '+T.ObjTyp+' IF Exists '+QName+CrLf) as Sql
Where QName NOT IN ('[dbo].[EnumsAndOptions]','[dbo].[TemplateReplace]', '[dbo].[Version]')
Print @Sql
Exec (@Sql)
GO
-- Configure the Database Mail account, profile and SQL Server Agent operator for this source.
Create Or Alter Proc Dbo.EmailSetup
As
Begin
  Set nocount on

  -------------------------------------------------------------
  -- Configure Database Mail for FullQryAudit.
  -------------------------------------------------------------
  If not Exists
     (
     Select *
     From  sys.configurations
     Where name = 'show advanced options'
       And value_in_use = 1
     )
  Begin
    EXEC sp_configure 'show advanced options', 1
    Reconfigure
  End

  -- Enable Database Mail XPs if necessary.
  If not Exists
     (
      Select *
		   From  sys.configurations
		   Where name = 'Database Mail XPs'
		     And value_in_use = 1
		   )
  Begin
    EXEC sp_configure 'Database Mail XPs', 1
    Reconfigure
  End

  DECLARE
    @profile_name sysname
  , @account_name sysname
  , @SMTP_servername sysname
  , @email_address NVARCHAR(128)
  , @display_name NVARCHAR(128)
  , @rv INT


  -- Set profil name here
  SET @profile_name = DB_NAME() + N'_EmailProfile';

  SET @account_name = lower(replace(convert(sysname, Serverproperty('servername')), '\', '.'))+'.'+DB_NAME()

  -- Derive the account name for this deployment.
  SET @email_address = lower(@account_name+'@FullQryAudit.com')
  SET @display_name = lower(convert(sysname, Serverproperty('servername'))+' : FullQryAudit ')

  -- Remove the existing account if present.
  If Exists (Select * From msdb.dbo.sysmail_account WHERE name = @account_name )
  Begin
    Exec @rv = msdb.dbo.sysmail_delete_account_sp  @account_name = @account_name
    If @rv <> 0
    Begin
      Raiserror('Cannot remove existing database mail account (%s)', 16, 1, @account_Name);
      return
    End
  End;

  -- Remove the existing profile if present.
  If Exists (Select * From msdb.dbo.sysmail_profile WHERE name = @profile_name)
  Begin
    Exec @rv = msdb.dbo.sysmail_delete_profile_sp @profile_name = @profile_name
    If @rv <> 0
    Begin
      Raiserror('Cannot remove existing database mail profile (%s)', 16, 1, @profile_name);
      return
    End
  End

  -- Group the mail configuration changes in one transaction.
  Begin transaction ;

  declare @profileId Int

  -- Add the profile
  Exec @rv = msdb.dbo.sysmail_add_profile_sp @profile_name = @profile_name

  If @rv<>0
  Begin
    Raiserror('Failure to create database mail profile (%s).', 16, 1, @profile_Name);
      Rollback transaction;
    return
  End;

    -- Grant access to the Database Mail profile.
  EXECUTE msdb.dbo.sysmail_add_principalprofile_sp
      @profile_name = @profile_name,
      @principal_name = 'public',
      @is_default = 1 ;

  Declare
    @SmtpMailServer Sysname
  , @SmtpMailPort Int
  , @SmtpMailEnableSSL Int
  , @EmailServerAccount sysname
  , @EmailServerPassword sysname

  Select
    @SmtpMailServer = E.mailserver_name
  , @SmtpMailPort = E.smtpPort
  , @SmtpMailEnableSSL = E.enable_ssl
  , @EmailServerAccount = E.EmailUsername
  , @EmailServerPassword = E.EmailPassword
  From Dbo.EnumsAndOptions as E

  -- Add the account
  Exec @rv = msdb.dbo.sysmail_add_account_sp
    @account_name = @account_name
  , @email_address = @email_address
  , @display_name = @display_name
  , @mailserver_name = @SmtpMailServer
  , @port = @SmtpMailPort
  , @enable_ssl = @SmtpMailEnableSSL
  , @username = @EmailServerAccount
  , @password = @EmailServerPassword;

  If @rv<>0
  Begin
    Raiserror('Failure to create database mail account (%s).', 16, 1, @account_Name) ;
      Rollback transaction;
    return
  End

  -- Associate the account with the profile.
  Exec @rv = msdb.dbo.sysmail_add_profileaccount_sp
    @profile_name = @profile_name
  , @account_name = @account_name
  , @sequence_number = 1 ;

  If @rv<>0
  Begin
    Raiserror('Failure when adding account (%s) to profile (%s).', 16, 1, @account_name, @profile_Name) ;
      Rollback transaction;
    return
  End;

  COMMIT transaction;

  Declare @email sysname
  Select @email=E.EMailForAlert from Dbo.EnumsAndOptions as E
  Declare @oper sysname Set @oper = DB_NAME() + N'_Operator'
  If exists(SELECT * FROM msdb.dbo.sysoperators Where name = @oper)
    Exec msdb.dbo.sp_delete_operator @name = @oper;
  Exec msdb.dbo.sp_add_operator @name = @oper, @email_address = @email

  EXEC  Msdb.dbo.sp_send_dbmail
    @profile_name = @profile_name
  , @recipients = @email
  , @importance = 'High'
  , @subject = 'FullQryAudit Email setup completed'
  , @body = 'Test email for Audit Email Setup'
  , @body_format = 'HTML'

End -- dbo.EmailSetup
GO
-- Apply the mail settings for this database.
EXEC dbo.EmailSetup
GO
Create or Alter Function dbo.ViewLastJobExec(@DeploymentName sysname)
Returns Table
as
Return
Select R.Status, H.*
From
  (Select DeploymentName=@DeploymentName) as Prm
  CROSS APPLY
  (
  -- Use the job history boundaries to identify a single execution.
  Select Top 1
    JobLimits.*
  , JobOrderFromLast=DENSE_RANK() Over (Order by jobEndInstanceId Desc, prevJobEndInstanceId)
  From
    (
    -- Identify the history row that marks the end of a job execution.
    -- Also identify the summary row for the previous execution.
    Select
      job_id
    , jobEndInstanceId
    -- Find the end of the preceding execution.
    , prevJobEndInstanceId=LAG(jobEndInstanceId, 1, 0) Over (Order by jobEndInstanceId)
    From
      ( -- Use job summary rows as execution boundaries.
      select H.job_id, jobEndInstanceId=H.instance_id
      from
        -- Restrict the search to summary rows for the requested job.
        (Select job_id, Step_Id=0 From Msdb.dbo.sysjobs as J where j.name = Prm.DeploymentName) as J
        -- Order the execution boundaries by history ID.
        -- Only step 0 represents the job summary.
        join msdb.dbo.sysjobhistory as H
        On H.job_id = J.job_id
        And H.step_id=J.Step_Id
      ) as jobEndInstanceId
    ) as JobLimits
  Order By JobOrderFromLast
  ) as JobInOrderFromLast
  -- Include the steps after the previous summary through the current summary.
  -- Restrict the range to this job because history IDs are shared across jobs.
  Join Msdb.dbo.sysjobhistory as H
  ON  H.job_id = JobInOrderFromLast.job_id
  And H.instance_id <= JobInOrderFromLast.jobEndInstanceId
  And H.instance_id > JobInOrderFromLast.prevJobEndInstanceId

  OUTER APPLY
  (
  SELECT Status = 'Failed' WHERE run_status = 0     UNION ALL
  SELECT Status = 'Succeeded' WHERE run_status = 1     UNION ALL
  SELECT Status = 'Retry' WHERE run_status = 2    UNION ALL
  SELECT Status = 'Canceled' WHERE run_status = 3    UNION ALL
  SELECT Status = 'In Progress' WHERE run_status = 4
  ) AS R
GO
Create or Alter View dbo.ShowLastJobStatus
as
Select Status, Msgs
from
  (select crLf=NCHAR(13)+NCHAR(10)) as crlf
  cross apply
  (
  Select Status=Convert(nvarchar(20),null),Msgs = 'Status from previous FullQryAudit job execution ' Union all
  Select Status, Msgs=Message+CrLf From dbo.ViewLastJobExec(DB_NAME())
  ) as Msgs
GO
-- Procedure to send an email using the Database Mail feature in SQL Server.
-- Parameters:
--   @msg: The body of the email.
--   @Now: Determines the type of email to send (1 for an audit stop alert, 0 for a last execution report).
CREATE OR ALTER PROCEDURE dbo.SendEmail @msg NVARCHAR(MAX), @Now Int = 1
AS
BEGIN
  -- Declare variables for the email profile name and recipient address.
  Declare @profile_name SysName;
  Declare @email_address SysName;

  -- Retrieve email profile and recipient address from the configuration table.
  Select @profile_name = DB_NAME() + N'_EmailProfile', @email_address = E.EMailForAlert
  From dbo.EnumsAndOptions as E;

  -- Declare a variable for dynamically generated SQL.
  Declare @Sql Nvarchar(max);

  -- Generate the email subject dynamically based on the @Now parameter.
  Select @Sql = sql
  From
    (
    -- Case: Audit stopped with an issue to investigate.
    Select Subject = '"FullQryAudit: Audit stopped, problem to investigate in the audit of queries"'
    Where @Now = 1
    UNION ALL
    -- Case: Report of the last execution of FullQryAudit.
    Select Subject = '"FullQryAudit: Report of the last execution of FullQryAudit"'
    Where @Now = 0
    ) as Subject
    CROSS JOIN
    (
    -- Template for the email to be sent using Database Mail.
    Select
      t0 =
      N'
      EXEC  Msdb.dbo.sp_send_dbmail
        @profile_name = @profile_name
      , @recipients = @email_Address
      , @importance = "High"
      , @subject = #Subject#
      , @body = @msg
      , @body_format = "HTML"
      '
    ) as t0
    -- Replace the placeholder in the template with the actual subject.
    CROSS APPLY (Select t1 = REPLACE(t0, '#Subject#', subject)) as t1
    -- Replace double quotes in the template with single quotes for SQL compatibility.
    CROSS APPLY (Select Sql = REPLACE(t1, '"', '''')) as Sql;

  -- Execute the dynamically generated SQL to send the email.
  Exec dbo.sp_executeSql
    @Sql
  , N'@profile_name sysname, @email_Address sysname, @msg NVARCHAR(MAX)'
  , @profile_Name
  , @Email_address
  , @Msg;
END
GO
-- Function to format runtime error messages based on a custom template or default template.
-- Parameters:
--   @MsgTemplate: The custom error message template (if NULL, uses the default template from EnumsAndOptions).
--   @error_number: The error number of the runtime error.
--   @error_severity: The severity level of the error.
--   @error_state: The state code of the error.
--   @error_line: The line number where the error occurred.
--   @error_procedure: The name of the stored procedure or function in which the error occurred.
--   @error_message: The text description of the error.
-- Returns:
--   A table with the formatted error message based on the provided inputs and the error message template.
Create Or Alter Function dbo.FormatRunTimeMsg
(
  @MsgTemplate Nvarchar(max), -- Custom template for error message formatting.
  @error_number Int, -- Error number from the SQL Server error context.
  @error_severity Int, -- Severity level of the error.
  @error_state int, -- Error state code.
  @error_line Int, -- Line number where the error occurred.
  @error_procedure nvarchar(128), -- Name of the module where the error occurred.
  @error_message nvarchar(4000) -- Error message text.
)
Returns Table
as
Return
(
Select *
From
  -- Retrieve the error message template from the configuration table or use the provided one.
  (Select ErrorMsgFormatTemplate=ISNULL(@MsgTemplate, E.ErrMsgTemplate) From Dbo.EnumsAndOptions as E) as MsgTemplate
  -- Populate the runtime error details.
  CROSS APPLY (Select ErrMessage=@error_message) as ErrMessage
  CROSS APPLY (Select ErrNumber=@error_number) as ErrNumber
  CROSS APPLY (Select ErrSeverity=@error_severity) as ErrSeverity
  CROSS APPLY (Select ErrState=@error_state) as ErrState
  CROSS APPLY (Select ErrLine=@error_line) as ErrLine
  CROSS APPLY (Select ErrProcedure=@error_procedure) as vStdErrProcedure
  -- Replace placeholders in the template with actual error details.
  CROSS APPLY (Select FmtErrMsg0=Replace(ErrorMsgFormatTemplate, '#ErrMessage#', ErrMessage) ) as FmtStdErrMsg0
  CROSS APPLY (Select FmtErrMsg1=Replace(FmtErrMsg0, '#ErrNumber#', CAST(ErrNumber as nvarchar)) ) as FmtErrMsg1
  CROSS APPLY (Select FmtErrMsg2=Replace(FmtErrMsg1, '#ErrSeverity#', CAST(ErrSeverity as nvarchar)) ) as FmtErrMsg2
  CROSS APPLY (Select FmtErrMsg3=Replace(FmtErrMsg2, '#ErrState#', CAST(ErrState as nvarchar)) ) as FmtErrMsg3
  -- Include the line number and module name when available.
  CROSS APPLY (Select AtPos0=ISNULL(' at Line:'+CAST(ErrLine as nvarchar), '') ) as vAtPos0
  CROSS APPLY (Select AtPos=AtPos0+ISNULL(' in Sql Module:'+ErrProcedure,'')) as AtPos
  CROSS APPLY (Select ErrMsg=Replace(FmtErrMsg3, '#atPos#', AtPos) ) as FmtErrMsg
)
GO

-- Format the current CATCH context using the supplied template or the configured default.
CREATE OR ALTER FUNCTION dbo.FormatCurrentMsg (@MsgTemplate nvarchar(4000))
Returns table
as
Return
  Select *
  From
  dbo.FormatRunTimeMsg
  (
    @MsgTemplate, -- Custom template for error message formatting.
    ERROR_NUMBER(), -- Error number from the current CATCH block.
    ERROR_SEVERITY(), -- Severity of the last error.
    ERROR_STATE(), -- State code of the last error.
    ERROR_LINE(), -- Line number of the last error.
    ERROR_PROCEDURE(), -- Procedure or function where the last error occurred.
    ERROR_MESSAGE() -- Text message of the last error.
  ) as Fmt
GO
-- Producer login, LOGON trigger and XE installation moved to QueryAuditToolForMSSql.Producer.sql.

-- -----------------------------------------------------------------------------------------------
-- A checkpoint records the last fully processed buffer in one XEL file.
-- XE run references are maintained separately in dbo.SessionStartTime.
-- ----------------------------------------------------------------------------------------------------

  IF OBJECT_ID(N'tempdb..#DropSchema', N'U') IS NOT NULL
    DROP TABLE IF EXISTS dbo.ExtEvProcessedChkPoint;
  Create table dbo.ExtEvProcessedChkPoint
  (
    evFileName nvarchar(260) -- Full path of the file containing the last fully processed buffer.
  , OfBufferOffset bigint -- Buffer position within the file. Several events can share this offset.
  , ChkPointTime datetimeoffset(7) Default SYSDATETIMEOFFSET()
  , FileCreatetime datetimeoffset(7) NULL -- UTC (+00:00) timestamp derived from the file name, with 100 ns precision.
  , NextEvFileName nvarchar(260) NULL -- Immediate successor in file name order, or NULL if none is known.
  , Committed bit NOT NULL Default 0 -- Set to 1 at the end of processing. The change becomes durable at COMMIT.
  );
  create index iChkPointTime on dbo.ExtEvProcessedChkPoint(ChkPointTime);
  create index iEvFileName on dbo.ExtEvProcessedChkPoint (evFileName);

-- Keep the connection details emitted by the LOGON trigger so the consumer can
-- match each SQL event to the preceding login for the same session ID.
--

  IF OBJECT_ID(N'tempdb..#DropSchema', N'U') IS NOT NULL
    DROP TABLE IF EXISTS Dbo.ConnectionsHistory;
  CREATE TABLE Dbo.ConnectionsHistory
  (
	  LoginName nvarchar(256) NOT NULL
  , Session_id smallint NOT NULL
  , LoginTime datetimeoffset(7) NOT NULL -- Regional login timestamp with its UTC offset.
  , Client_net_address nvarchar(48) NULL
  , client_app_name sysname
  , SessionStartTime datetimeoffset(7) Not NULL
  , event_sequence BigInt Not NULL
  )
GO

  Create clustered index iConnectionsHistory
  On Dbo.ConnectionsHistory (Session_id, SessionStartTime desc, Event_Sequence Desc, loginTime)

  Create index iSessionStartTime
  On Dbo.ConnectionsHistory (SessionStartTime desc)
GO

--------------------------------------------------------------------------------------------
-- Store audited statements, connection details and execution statistics.
--------------------------------------------------------------------------------------------
  IF OBJECT_ID(N'tempdb..#DropSchema', N'U') IS NOT NULL
    DROP TABLE IF EXISTS dbo.FullAudit;
  CREATE TABLE dbo.FullAudit
  (
    server_principal_name varchar(50) NULL
  , event_time datetimeOffset(7) NULL
  , Client_net_address nvarchar(48) NULL
  ,	session_id int NULL
  , client_app_name sysname NULL
  , database_name sysname NULL
  --, sql_batch nvarchar(max)
  --, line_number int
  , statement nvarchar(max) NULL
  -- Distinguish sequence numbers reused after an XE restart.
  -- The audit lookup also compares event_time and event_sequence.
  , SessionStartTime datetimeoffset(7)
  , event_sequence BigInt
  , DurMicroSec BigInt NULL
  , cpu_time BigInt NULL
  , logical_reads BigInt NULL
  , writes BigInt NULL
  , row_count BigInt NULL
  , physical_reads BigInt NULL
  )

  Create Index iSeqEvents On dbo.FullAudit (event_time, SessionStartTime, Event_Sequence)

  Create Index iUserTime On dbo.FullAudit (server_principal_name, event_time)
GO
-------------------------------------------------------------------
-- Record operational messages and errors for this producer.
--------------------------------------------------------------------

  IF OBJECT_ID(N'tempdb..#DropSchema', N'U') IS NOT NULL
    DROP TABLE IF EXISTS dbo.ProcessAuditLog;
  CREATE TABLE dbo.ProcessAuditLog
  (
    MsgDate datetime2(7) default SYSDATETIME()
  , fileCreationTime datetimeoffset(7)
  , Msg nvarchar(max) NULL
  )
  create clustered index iMsgDate on dbo.ProcessAuditLog(MsgDate Desc)

-- Index order supports recent-first queries; use ORDER BY MsgDate DESC in those queries.
GO
--
-- Choose the compression setting for dbo tables according to the consumer edition.
--
Set Nocount on
Declare @Sql nvarchar(max)=''
select @Sql=@Sql+Sql+NCHAR(10) -- Append one rebuild statement per matching row.
From
  (
  select
    Edition=cast(SERVERPROPERTY('Edition') as sysname)
  , CompressTemplate='ALTER TABLE #Tab# REBUILD WITH (DATA_COMPRESSION = #Opt#); '
  , Dot='.'
  ) as Edition
  JOIN -- Skip editions without a configured compression option.
  (Values
     ('%Developer Edition%','PAGE')
  ,  ('%Enterprise Edition%', 'PAGE')
  ,  ('%Standard Edition%', 'ROW')
  ,  ('%Azure SQL%', 'PAGE')
  ) CompressOpt (LikeEdition, Opt)
  ON Edition Like CompressOpt.LikeEdition
  CROSS APPLY
  (
  select Tab=OBJECT_SCHEMA_NAME(object_id)+Dot+name, object_id
  From sys.tables
  Where OBJECT_SCHEMA_NAME(object_id)='dbo'
  ) as Tab
  CROSS APPLY (Select Sql0=Replace(CompressTemplate, '#Tab#', Tab) ) as Sql0
  CROSS APPLY (Select Sql=Replace(sql0, '#Opt#', Opt) ) as Sql
  CROSS APPLY -- Select uncompressed storage only.
  (
  SELECT
    p.data_compression_desc AS CompressionType
  FROM
    sys.partitions AS p
    JOIN sys.indexes AS i
    ON  p.object_id = i.object_id
    AND p.index_id = i.index_id
    AND (I.index_id=0 Or i.type_desc = 'CLUSTERED') -- Use index 0 for a heap or the clustered index for a clustered table.
  Where
      p.object_id = Tab.object_id
  And p.data_compression_desc = 'NONE'
  ) as ACompresser
Print @Sql
Exec (@Sql)
GO

CREATE Or Alter Function dbo.ExtractFileCreationTimeFromFileName (@DirEvFileName Nvarchar(255))
Returns Table
AS
------------------------------------------------------------------------------------------------------------
-- I could've left this part of the code into the next function but it could be useful
-- for tests on existing data, as it may get the date from stored filename
-- because of this reason I accept a
------------------------------------------------------------------------------------------------------------
RETURN
  Select *
  FROM
    (Select prmDirFileN=@DirEvFileName) as Prm
    -- some extr columns pour validation purpose.
    CROSS APPLY (Select prmPosBS=len(prmDirFileN)-CHARINDEX('\', Reverse(prmDirFileN))+1) as PosBS
    CROSS APPLY (Select prmDirFileNPlain=STUFF(prmDirFileN, 1, prmPosBS, '')) as prmDirFileNPlain
    CROSS APPLY (Select PrmDirectory=Substring(prmDirFileN, 1, prmPosBS)) as Directory
    -- Remove the .xel extension and extract the digits after the final underscore.
    CROSS APPLY (Select BaseName=LEFT(prmDirFileN,LEN(prmDirFileN)-4)) as B
    CROSS APPLY (Select DateNumSection=RIGHT(B.BaseName,NULLIF(CHARINDEX('_',REVERSE(B.BaseName)),0)-1)) as S
    CROSS APPLY (Select FileTimeValue=TRY_CONVERT(bigint,S.DateNumSection)) as F

    -- FILETIME counts 100 ns intervals since midnight UTC on January 1, 1601.
    -- Use bigint for integer arithmetic until each DATEADD argument fits in an int.
    CROSS APPLY (Select UnitsOf100nsPerSecond=CONVERT(bigint,10000000)) as UnitsOf100nsPerSecond
    CROSS APPLY (Select SecondsPerDay=86400) as SecondsPerDay
    CROSS APPLY (Select NanosecondsPerUnit=100) as NanosecondsPerUnit
    CROSS APPLY (Select FileTimeEpochUtc=CONVERT(datetime2(7),'16010101',112)) as FileTimeEpochUtc
    CROSS APPLY (Select UnitsOf100nsPerDay=UnitsOf100nsPerSecond*SecondsPerDay) as UnitsOf100nsPerDay

    -- Count whole days since the FILETIME epoch.
    CROSS APPLY (Select WholeDaysSinceEpoch=CONVERT(int,F.FileTimeValue/UnitsOf100nsPerDay)) as WholeDaysSinceEpoch

    -- Keep the total number of elapsed seconds as a bigint.
    CROSS APPLY (Select WholeSecondsSinceEpoch=FileTimeValue/UnitsOf100nsPerSecond) as WholeSecondsSinceEpoch

    -- Remove whole days before converting to int. The remainder ranges from 0 to 86,399 seconds.
    CROSS APPLY (Select SecondsSinceMidnight=CONVERT(int,WholeSecondsSinceEpoch % SecondsPerDay)) as SecondsSinceMidnight

    -- Express the fractional second in nanoseconds, from 0 to 999,999,900.
    CROSS APPLY (Select NanosecondsWithinSecond=CONVERT(int,(FileTimeValue % UnitsOf100nsPerSecond)*NanosecondsPerUnit)) as NanosecondsWithinSecond

    -- Construct the UTC date at midnight.
    CROSS APPLY (Select FileDateAtMidnightUtc=DATEADD(DAY,WholeDaysSinceEpoch,FileTimeEpochUtc)) as FileDateAtMidnightUtc

    -- Add the whole seconds elapsed since midnight.
    CROSS APPLY (Select FileDateToSecondUtc=DATEADD(SECOND,SecondsSinceMidnight,FileDateAtMidnightUtc)) as FileDateToSecondUtc

    -- Add the fractional second at 100 ns precision.
    CROSS APPLY (Select FileDateWithFractionUtc=DATEADD(NANOSECOND,NanosecondsWithinSecond,FileDateToSecondUtc)) as FileDateWithFractionUtc

    -- Attach the known UTC offset explicitly after the datetime2(7) FILETIME arithmetic.
    CROSS APPLY (Select FileCreationTimeFromNameUtc=FileDateWithFractionUtc AT TIME ZONE 'UTC') as FileCreationTimeFromNameUtc

    -- Keep UTC for checkpoints; expose the same instant with its regional offset for diagnostics and session fallback.
    CROSS APPLY (Select FileCreationTimeFromNameRegional=FileCreationTimeFromNameUtc AT TIME ZONE 'Eastern Standard Time') as FileCreationTimeFromNameRegional

GO
Create or Alter Function dbo.DirFromTraceDirOnly (@evFileName Nvarchar(255))
Returns Table
------------------------------------------------------------------------------------------------------------
-- List only files in the configured capture directory.
-- Decode the numeric XE file name suffix as a UTC datetimeoffset(7) timestamp.
-- This value is independent of the Windows creation_time attribute.
-- Expose the regional name timestamp and Windows timestamps for diagnostics.
------------------------------------------------------------------------------------------------------------
as
Return
  Select evFileName=Dir.full_filesystem_path, Dir.file_or_directory_name, Dir.parent_directory
       , Dir.last_write_time, Dir.last_access_time
       , prmDirFileN, prmPosBS, prmDirFileNPlain, PrmDirectory
       , HistorySeq = ROW_NUMBER() OVER (ORDER BY Dir.file_or_directory_name)
       , Extr.BaseName, Extr.DateNumSection, Extr.FileTimeValue
       , Extr.FileCreationTimeFromNameUtc
       , Extr.FileCreationTimeFromNameRegional
       , Dir.creation_time
  From
    (Select prmEvFileName=@evFileName, E.RepFichTrc, E.MatchFichTrc From dbo.EnumsAndOptions as E) as Opt
    -- get data on disk
    CROSS APPLY sys.dm_os_enumerate_filesystem(Opt.RepFichTrc, MatchFichTrc) as Dir
    CROSS APPLY dbo.ExtractFileCreationTimeFromFileName(Dir.full_filesystem_path) As Extr
    -- Exclude subdirectories and optionally restrict the result to the requested file.
  Where Dir.parent_directory = Opt.RepFichTrc
    And ISNULL(Extr.prmDirFileN, Dir.full_filesystem_path) = Dir.full_filesystem_path
--Select D.* From dbo.DirFromTraceDirOnly(NULL) as d
--Select D.* From dbo.DirFromTraceDirOnly('D:\_tmp\FullQryAudit\FullQryAudit_0_133928559564960000.Xel') as D
-- Verify that a matching file in a subdirectory is excluded.
--Select D.* From dbo.DirFromTraceDirOnly('D:\_Tmp\FullQryAudit\Difficulte\FullQryAudit_0_133839810055430000.Xel') as D
-- Select D.* From dbo.DirFromTraceDirOnly('D:\_Tmp\FullQryAudit\FullQryAudit_0_133839810055430000.Xel') as D
GO
-- ------------------------------------------------------------------------------------------------------------
-- Store reference session timestamp for file
-- Managed in main procedure.
-- ------------------------------------------------------------------------------------------------------------
IF OBJECT_ID(N'tempdb..#DropSchema', N'U') IS NOT NULL
  DROP TABLE IF EXISTS dbo.SessionStartTime;
CREATE TABLE dbo.SessionStartTime
(
  EvFileName       NVARCHAR(260)
, SessionStartTime datetimeoffset(7) NULL
);
go
-- The consumer uses file names and checkpoints because the active XE target is local to the producer.
Create Or Alter Function dbo.GetNextEvents (@evFileName Nvarchar(256), @fileOffset BigInt)
Returns Table
as
Return
(
  --------------------------------------------------------------------------------------------------------------
  --
  -- Select one event file and read its events after the last fully processed buffer.
  -- With NULL parameters, resume from the latest checkpoint in dbo.ExtEvProcessedChkPoint.
  -- An explicit filename overrides automatic selection for inspection; a NULL fileOffset
  -- reads from the beginning. This function does not modify checkpoints or files.
  --
  -- A file offset identifies a buffer that may contain several events.
  -- fileOffsetNextEvents is the offset returned by the XE reader. A NULL value marks
  -- the tracking row preserved by OUTER APPLY when the selected file has no new events.
  -- CurrentOrNewerfileOffset preserves the starting offset on that row for retries
  -- and checkpoint updates. If no file is selected, the function returns no rows.
  --
  -- SessionStartTime identifies the XE run in Eastern time with its UTC offset.
  -- Sequence 1 starts a run using the regional creation time of this file.
  -- Otherwise reuse the reference stored for this filename, falling back to the
  -- regional creation time only when no reference is available.
  -- An empty read still returns the candidate reference on its tracking row.
  --
  -- Caller responsibilities for dbo.CompleteQueryAuditWithConnectionInfo:
  -- 1. Wait when no file is selected, or when no events and no successor are returned.
  -- 2. Save file-to-run references before cleanup. Commit the greatest buffer offset
  --    and any known successor in the same transaction as the audit data.
  -- 3. When no events remain but a successor is returned, record file completion even
  --    without new audit rows. Preserve the previously processed offset.
  -- 4. Delete completed files only after COMMIT, then remove their checkpoints after
  --    confirming deletion. Keep failed deletions recorded so they can be retried.
  --
  -- The caller loads the next batch before cleanup. An older file still present
  -- may be a restored file to read from the beginning.
  --------------------------------------------------------------------------------------------------------------

  --Declare @evFileName Nvarchar(256), @fileOffset BigInt
  Select
    ToGo.EvFileName
  , CurrentOrNewerfileOffset
  , fileOffsetNextEvents
  , Ev.Event_name
  , ev.Event_Sequence
  , Ev.Event_time
  , ev.event_data
  , ToGo.fileCreateTime -- UTC datetimeoffset(7) (+00:00), retained in checkpoints.
  , ToGo.fileCreateTimeRegional -- Regional datetimeoffset(7), including on an empty tracking row.
  , NextEvFileName.NextEvFileName
  , SessionStartTime.SessionStartTime
  -- Number the final result, including an empty-file tracking row. The caller captures
  -- row 1 as the batch metadata; this number has no XE ordering or checkpoint meaning.
  , BatchRowNumber = ROW_NUMBER() OVER (ORDER BY (SELECT NULL))
  , Ev.LastfileOffsetInBatch
  From
    -- Name the input values and selection conditions to make each decision explicit.

    (Select pEvFileName = @evFileName, pfileOffset=@fileOffset) as Prm
    -- An explicit filename selects inspection mode and overrides automatic selection.
    CROSS APPLY (Select SpecificParam=IIF(pEvFileName IS NOT NULL, 1, 0)) as SpecificParam
    -- The checkpoint table may be empty at startup, after cleanup, or after a manual reset.
    -- OUTER APPLY preserves the input row when no checkpoint exists.
    -- Read the file name, buffer offset and known successor from the latest checkpoint.
    OUTER APPLY
    (
    Select Top 1 -- Most recent processing checkpoint, not the greatest filename.
      ChkPEvFileName=evFileName
    , ChkPOfBufferOffset=OfBufferOffset
    , ChkPfileCreateTime=fileCreateTime
    -- File creation time is persisted in UTC; reconstruct its regional representation without another directory lookup.
    , ChkPfileCreateTimeRegional=fileCreateTime AT TIME ZONE 'Eastern Standard Time'
    , ChkPNextEvFileName=NextEvFileName
    From dbo.ExtEvProcessedChkPoint
    Order by ChkPointTime desc
    ) as LastChkPoint
    -- This named 0/1 indicator states whether a successor was already recorded.
    CROSS APPLY (Select NextEvFileFoundAtPreviousChkPoint = IIF(ChkPNextEvFileName IS NOT NULL, 1, 0)) as NextEvFileFoundAtPreviousChkPoint
    -- Find the oldest filename preceding the checkpoint file, for example after a restore.
    -- Without a checkpoint, this branch finds nothing; Newer handles the initial selection.
    OUTER APPLY
    (
    Select Top 1
      OldestEvFileName=D.evFileName
    , OldestNofileOffset=NULL
    , OldestfileCreateTime=D.FileCreationTimeFromNameUtc
    , OldestfileCreateTimeRegional=D.FileCreationTimeFromNameRegional
    From
      dbo.DirFromTraceDirOnly(NULL) as D
    Where D.evFileName < ChkPEvFileName
    Order By D.evFileName
    ) as Oldest
    -- Find the first filename after the checkpoint file, or the first file if no checkpoint exists.
    OUTER APPLY
    (
    Select Top 1
      NewerEvFileName=EvFileName
    , NewerNofileOffset=NULL
    , NewerfileCreateTime=D.FileCreationTimeFromNameUtc
    , NewerfileCreateTimeRegional=D.FileCreationTimeFromNameRegional
    From
      dbo.DirFromTraceDirOnly(NULL) as D
    Where D.evFileName > ISNULL(ChkPEvFileName , '')
    Order By D.evFileName
    ) as Newer
    /*
    Candidate selection priority:
     1. Inspect the explicitly requested file, if it is present in the configured directory.
     2. Continue the checkpoint file while no successor has been recorded, or while
        a read after its checkpoint still returns events.
     3. Read the oldest earlier file when eligible and no continuation takes priority.
     4. Read the first later file, or the first available file at startup.
    The numeric prefixes make ORDER BY Priority select the first eligible candidate.
     */
    CROSS APPLY (Select ParamSpecified='1-ParamSpecified', StillWorkingOnFile='2-StillWorkingOnFile', OldestFileExist='3-OldestFileExist', NewerFileExist='4-NewerFileExist') as Const
    CROSS APPLY
    (
    Select Top 1 * -- Select the eligible candidate with the highest priority.
    From
      (
      Select Priority=Const.ParamSpecified, EvFileName=pEvFileName, EvFileNameForfileOffset, fileOffsetToStart=pfileOffset, fileCreateTime= D.FileCreationTimeFromNameUtc, fileCreateTimeRegional=D.FileCreationTimeFromNameRegional
      From
        dbo.DirFromTraceDirOnly(NULL) as D
        CROSS APPLY (Select EvFileNameForfileOffset=IIF(pfileOffset IS NOT NULL, pEvFileName, NULL)) as Prm
      Where SpecificParam=1 And D.evFileName =pEvFileName
      UNION ALL
      Select Priority=Const.StillWorkingOnFile, EvFileName=ChkPEvFileName, EvFileNameForfileOffset=ChkPEvFileName, fileOffsetToStart=ChkPOfBufferOffset,  fileCreateTime=ChkPfileCreateTime, fileCreateTimeRegional=ChkPfileCreateTimeRegional
      Where SpecificParam=0
        And ChkPOfBufferOffset > 0 -- 0  is an artificial value put dbo.ExtEvProcessedChkPoint to end processing of this file
        And ChkPEvFileName IS NOT NULL -- A checkpoint file is available to resume.
        -- No recorded successor: keep selecting this file, even when no events are available yet.
        -- Recorded successor: check for unread buffers before allowing another candidate.
        -- A successful existence check keeps this candidate ahead of older and newer files.
        And (  NextEvFileFoundAtPreviousChkPoint = 0
            Or Exists (Select * From sys.fn_xe_file_target_read_file(ChkPEvFileName, NULL, ChkPEvFileName, ChkPOfBufferOffset))
            )
      UNION ALL
      Select Priority=Const.OldestFileExist, EvFileName=OldestEvFileName, EvFileNameForfileOffset=NULL, fileOffsetToStart=NULL, fileCreateTime=OldestfileCreateTime, fileCreateTimeRegional=OldestfileCreateTimeRegional
      Where SpecificParam=0
        And OldestEvFileName IS NOT NULL
        And (ChkPEvFileName IS NULL OR NextEvFileFoundAtPreviousChkPoint = 1)
      UNION ALL
      Select Priority=Const.NewerFileExist, EvFileName=NewerEvFileName, EvFileNameForfileOffset=NULL, fileOffsetToStart=NULL, fileCreateTime=NewerfileCreateTime, fileCreateTimeRegional=NewerfileCreateTimeRegional
      Where SpecificParam=0
        And NewerEvFileName IS NOT NULL
        And (ChkPEvFileName IS NULL OR NextEvFileFoundAtPreviousChkPoint = 1)
      ) as Candidates
    Order By Candidates.Priority
    ) as ToGo
    -- Find the immediate successor by filename order relative to the selected file.
    -- This is evidence for file completion, not necessarily the next processing candidate:
    -- restored older files can take priority. Inspection mode does not return a successor.
    OUTER APPLY
    (
    Select Top 1 NextEvFileName=EvFileName
    From
      dbo.DirFromTraceDirOnly(NULL) as D
    Where D.evFileName > ToGo.EvFileName
      And SpecificParam=0
    Order By D.evFileName
    ) as NextEvFileName

    -- SessionStartTime is set for NextEvFileName And EvFile upon info returned by this function
    -- so it may be empty here
    OUTER APPLY
    (
    Select S.SessionStartTime
    From Dbo.SessionStartTime S
    Where S.EvFileName = Togo.EvFileName
    ) as SessionStartTimeSet

    -- Read the selected file, skipping the specified buffer and all earlier buffers.
    -- OUTER APPLY preserves the file information if no events are returned.
    OUTER APPLY
    (
    Select
      xEvents.event_data
    , Event_name
    , Event_Sequence
    , F.file_Offset
    , Event_time
    -- Propagate a detected run start to every event returned by this read.
    -- The window covers the complete read; an outer TOP 1 does not guarantee an early stop.
    , ResetSessionStartTime = Max(ASessionStartTime) Over (Partition By NULL)
    -- Every event carries the greatest buffer offset returned by this read.
    -- On an empty read the outer tracking row has no new offset.
    , LastfileOffsetInBatch = MAX(F.file_Offset) OVER (PARTITION BY NULL)
    FROM
      sys.fn_xe_file_target_read_file(ToGo.EvFileName, NULL, ToGo.EvFileNameForfileOffset, ToGo.fileOffsetToStart) as F
      CROSS APPLY (SELECT CAST(event_data AS XML) AS event_data) AS xEvents
      CROSS APPLY (Select event_name = xEvents.event_data.value('(event/@name)[1]', 'varchar(50)')) as Event_name
      CROSS APPLY (Select Event_Sequence = xEvents.event_data.value('(event/action[@name="event_sequence"]/value)[1]', 'bigint')) as Event_Sequence
      -- Sequence 1 identifies a new run. Use the file's regional creation time as its
      -- reference; opening a rollover file alone must not reset that reference.
      OUTER APPLY (Select ASessionStartTime = ToGo.fileCreateTimeRegional Where Event_Sequence=1) as ASessionStartTime
      -- XE timestamps are UTC; expose event_time in the regional Eastern time zone for analysis.
      CROSS APPLY (select event_time = xEvents.event_data.value('(event/@timestamp)[1]', 'datetime2(7)') AT TIME ZONE 'UTC' AT TIME ZONE 'Eastern Standard Time') as Event_time
    ) as ev
    -- Expose the raw offset for the presence check and the fallback offset for resuming.
    -- Both values can be NULL when the first read of a file returns no events.
    OUTER APPLY (Select fileOffsetNextEvents=ev.file_Offset) as fileOffsetNextEvents
    CROSS APPLY (Select CurrentOrNewerfileOffset = ISNULL(ev.file_offset, ToGo.fileOffsetToStart)) as CurrentOrNewerfileOffset
    -- Prefer the run start found in this read; otherwise keep the selected candidate,
    -- including when OUTER APPLY returned an empty-file tracking row.
    CROSS APPLY (Select SessionStartTime=COALESCE(ev.ResetSessionStartTime, SessionStartTimeSet.SessionStartTime, ToGo.fileCreateTimeRegional)) as SessionStartTime
)
GO
--------------------------------------------------------------------------------------------------------------
--
-- Decode the LOGON trigger payload for insertion into dbo.ConnectionsHistory.
--
--------------------------------------------------------------------------------------------------------------
Create Or Alter Function dbo.ExtractConnectionInfoFromEvents (@event_data as Xml, @EvFileName as Nvarchar(260))
Returns Table
as
Return
Select
  J.LoginName, J.LoginTime, J.Session_id, J.client_net_address, J.client_app_name
, Stable.SessionStartTime
, UserData, UserDataBin, UserDataHexString, event_data
From
  (Select event_data=@event_data, EvFileName=@EvFileName) as Prm
  -- Extract the hexadecimal representation of the user event payload.
  CROSS APPLY (SELECT UserDataHexString=event_data.value('(event/data[@name="user_data"]/value)[1]', 'nvarchar(max)')) AS UserDataHexString
  -- Decode the hexadecimal string into bytes.
  CROSS APPLY (SELECT UserDataBin = CONVERT(VARBINARY(MAX), '0x'+UserDataHexString, 1)) as UserDataBin
  -- Recover the Unicode JSON text serialized by the trigger.
  CROSS APPLY (Select UserData=CAST(UserDataBin as NVARCHAR(4000))) as UserData
  -- Read the connection fields from the JSON array.
  Outer APPLY
  (
  SELECT
    LoginName=JSON_VALUE(value, '$.LoginName')
  , LoginTime=CONVERT(datetimeoffset(7), JSON_VALUE(value, '$.LoginTime')) -- Preserve the producer offset.
  , Session_id=JSON_VALUE(value, '$.spid')
  , client_net_address=JSON_VALUE(value, '$.client_net_address')
  , client_app_name=JSON_VALUE(value, '$.client_app_name')
  FROM OPENJSON(UserData)
  ) as J
  -- Associate each login with the current XE run before inserting it into ConnectionsHistory.
  JOIN dbo.SessionStartTime as Stable
  On Stable.EvFileName=Prm.EvFileName
GO
go
  IF OBJECT_ID(N'tempdb..#DropSchema', N'U') IS NOT NULL
    DROP SEQUENCE IF EXISTS dbo.SeqImport;
  Create Sequence dbo.SeqImport as BigInt Start With 1 Increment by 1;
go
-- Enable diagnostic storage of the source events processed in each batch.
Create Or Alter Function dbo.ModeDebug ()
Returns int
Begin
 Return 0 -- Capture processed events in dbo.TraceDataModel for diagnostics.
End
GO
Create Or Alter Function dbo.MakeTraceInProfiler (@Msg Nvarchar(max))
Returns Nvarchar(Max)
As
Begin
  -- Build a statement that exposes the diagnostic message in SQL Server Profiler.
  Return('Declare @x sysname; set @x='''+@Msg+'''')
End
Go
-------------------------------------------------------------------------------
--
-- Process one XEL file at a time on the consumer. Read the events into #Tmp before
-- opening the transaction, then update connection history and enrich SQL events
-- with the client address and application name from the matching login.
-- Commit the audit rows and checkpoint together. Apply the configured retention
-- period and retry pending file deletions outside the transaction on the next pass.
--
--------------------------------------------------------------------------------------------

Create or Alter Proc dbo.CompleteQueryAuditWithConnectionInfo
as
Begin
  Set nocount on


  -- Capture runs independently on the producer; the consumer never starts it.

  -- Express runs manually. There is no Agent history to check.
  IF SERVERPROPERTY('EngineEdition') <> 4
  If Exists (Select * from dbo.ShowLastJobStatus Where Status <> 'Succeeded' Or Status is null)
  Begin
    Insert into dbo.ProcessAuditLog (Msg) Values ('Job restart occuring. Unless explicitely asked, possible causes may follow:')
    Declare @MsgStart Nvarchar(4000)
    Declare @br nvarchar(5) = '<br>'
    Set @MsgStart =
    N'<body>FullQryAudit Job is <b><u>NOW RESTARTED AND RUNNING</u></b> '+@br+@br+
    N'Please check reason of previous Shutdown of FullQryAudit Job with query:'+@br+@br+
    N'<b>Select * from dbo.ShowLastJobStatus<b>'+@br+@br+
    N'Last 3 messages and/or errors logged in dbo.ProcessAuditLog:'+@br+@br
    Select top 3 @MsgStart = @MsgStart+Msg+@br
    From
      dbo.ProcessAuditLog
      CROSS APPLY (Select MsgDateStr=Convert(nvarchar(27),MsgDate,121)) as MsgDateStr
      CROSS APPLY (Select MsgFmt = MsgDateStr+' / '+Msg) as MsgFmt
    order by MsgDate Desc
    Select @MsgStart = @MsgStart+'</body>'
    print @msgStart
    Exec dbo.SendEmail @msg=@MsgStart, @now=0
  End

  Begin Try

  Drop table if Exists #tmp
  -- Use the function result as the common schema for events and the captured batch row.
  Select Top (0) Ev.*
  Into #Tmp
  From dbo.GetNextEvents('', 0) as Ev

  -- Recreate the diagnostic table with the event columns and an import sequence number.
  Drop table if Exists Dbo.TraceDataModel
  Select SeqImport=Convert(BigInt, NULL), *
  Into Dbo.TraceDataModel
  From #tmp

--  From dbo.TraceDataModel

  Drop table if Exists #CurrentFileWithUnreadEventsAndNextFile
  -- Clone #Tmp so OUTPUT inserted.* can supply the captured row without a second column list.
  -- Only file metadata and CheckpointOffset drive processing here. The event columns
  -- belong to the arbitrary row numbered 1; they do not summarize the batch.
  Select Top (0) *, CheckpointOffset = CONVERT(bigint, NULL)
  Into #CurrentFileWithUnreadEventsAndNextFile
  From #Tmp

  While (1=1) -- Poll continuously, waiting when there is no work.
  Begin

    -- Load all events once and capture one row of file metadata from INSERT OUTPUT.
    -- A row number selects one OUTPUT row; TOP is not allowed over a nested DML source.
    -- The window aggregate in GetNextEvents gives every event the same run reference.
    -- Keep an empty-file tracking row until its metadata has been captured.
    Truncate table #CurrentFileWithUnreadEventsAndNextFile
    Truncate table #Tmp

    Insert into #CurrentFileWithUnreadEventsAndNextFile
    Select Loaded.*, CheckpointOffset = CONVERT(bigint, NULL)
    From
      (
      Insert into #Tmp
      Output inserted.*
      Select Ev.*
      From dbo.GetNextEvents(NULL, NULL) as Ev
      ) as Loaded
    Where Loaded.BatchRowNumber = 1
    Option (maxDop 1);

    -- The tracking row is not an event. Its metadata remains available for waiting,
    -- completing an empty file and linking a successor to an existing checkpoint.
    --Select * From #tmp order by fileOffsetNextEvents, Event_Sequence
    Delete From #Tmp Where fileOffsetNextEvents IS NULL

    -- Seed missing file references. A restored file must not overwrite the reference
    -- already reserved for the normal flow when it becomes the successor again.

    Insert Into dbo.SessionStartTime (SessionStartTime, EvFileName)
    Select C.SessionStartTime, C.EvFileName
    From
      (
      Select SessionStartTime, EvFileName From #CurrentFileWithUnreadEventsAndNextFile
      UNION ALL
      Select SessionStartTime, EvFileName=NextEvFileName From #CurrentFileWithUnreadEventsAndNextFile
      Where NextEvFileName IS NOT NULL
      ) as c
    Where
      Not Exists
      (
      Select * From dbo.SessionStartTime as S
      Where S.EvFileName = C.EvFileName
      )

    -- Sequence 1 can override an inherited reference. Apply the resolved value only
    -- to the current file, leaving any existing successor reference intact.
    Update S
    Set SessionStartTime = C.SessionStartTime
    From dbo.SessionStartTime as S
      JOIN #CurrentFileWithUnreadEventsAndNextFile as C
      ON C.EvFileName = S.EvFileName
    Where C.SessionStartTime IS NOT NULL
      And (S.SessionStartTime IS NULL Or S.SessionStartTime <> C.SessionStartTime)

    -- Retry pending deletions after capturing file references and before any wait.
    If @@TRANCOUNT <> 0
      Throw 50010, 'Event file cleanup must run outside a transaction.', 1;

    Declare @evFileName Nvarchar(260)
    Declare @evFileNameToDelete Nvarchar(260)
    Declare @evFileCreateTimeToDelete datetimeoffset(7)
    Declare @DeleteFileReturnCode int
    While (1=1)
    Begin
      --Select * From Dbo.ExtEvProcessedChkPoint
      Select @evFileNameToDelete = NULL, @evFileCreateTimeToDelete = NULL
      Select Top 1 @evFileNameToDelete = E.evFileName, @evFileCreateTimeToDelete = E.FileCreatetime
      From dbo.ExtEvProcessedChkPoint as E
      Where E.Committed = 1 And E.NextEvFileName IS NOT NULL
      Order By E.evFileName DESC

      If @evFileNameToDelete IS NULL
        Break

      If Exists (Select * From sys.dm_os_file_exists(@evFileNameToDelete) Where file_exists = 1)
      Begin
        Set @DeleteFileReturnCode = NULL
        Exec @DeleteFileReturnCode = master.sys.xp_delete_files @evFileNameToDelete

        -- On failure, leave the checkpoints in place so cleanup can resume after a restart.
        If @DeleteFileReturnCode IS NULL Or @DeleteFileReturnCode <> 0
        Begin
          Insert into dbo.ProcessAuditLog (fileCreationTime, msg)
          Select
            @evFileCreateTimeToDelete
          , msg='Error code returned by sys.xp_delete_files for '+@evFileNameToDelete+' is '+ISNULL(Convert(nvarchar,@DeleteFileReturnCode), 'NULL')

          Raiserror(N'Event file deletion failed: %s', 16, 1, @evFileNameToDelete);
        End
      End

      -- A previous attempt may have deleted the file before removing its checkpoints.
      -- Confirm that the parent directory is accessible before accepting a missing file.
      If Not Exists
        (
        Select * From sys.dm_os_file_exists(@evFileNameToDelete)
        Where file_exists = 0 And parent_directory_exists = 1
        )
      Begin
          Insert into dbo.ProcessAuditLog (fileCreationTime, msg)
          Select
            @evFileCreateTimeToDelete
          , msg='Event file deletion could not be confirmed for '+@evFileNameToDelete
        Raiserror(N'Event file deletion could not be confirmed: %s', 16, 1, @evFileNameToDelete);
      End

      Delete From dbo.ExtEvProcessedChkPoint Where evFileName = @evFileNameToDelete

      -- When a file is completely read and its content commited, no need to get this information anymore
      -- and if the upcoming file (NextEvFileName) have already been recorded with its sessionStartTime,
      -- it make easier to pass this info when it will become current later.
      Delete dbo.SessionStartTime Where EvFileName = @evFileNameToDelete

    End -- End of the file cleanup loop.

    If
      Not Exists (Select * From #CurrentFileWithUnreadEventsAndNextFile)
      Or Exists
      (
      Select *
      From #CurrentFileWithUnreadEventsAndNextFile
      Where fileOffsetNextEvents IS NULL And NextEvFileName IS NULL
      )
    Begin
      Waitfor Delay '00:00:05'
      Continue
    End

    -- The captured row already carries the maximum offset for the entire batch.
    -- A file empty since creation has no buffer to checkpoint. Once its successor
    -- exists, use zero to allow cleanup. Never substitute zero for a prior offset.
    Update Cur
    Set
      Cur.CheckpointOffset = -- select
      CheckpointOffset.CheckpointOffset
    From
      #CurrentFileWithUnreadEventsAndNextFile as Cur
      OUTER APPLY
      (
      Select EmptyCompletedFile = 1
      Where
          Cur.CurrentOrNewerfileOffset IS NULL
      And Cur.NextEvFileName IS NOT NULL
      And Cur.LastfileOffsetInBatch IS NULL
      ) as EmptyCompletedFile
      OUTER APPLY -- three outcomes CheckPointOffset = (LastFileOffsetInBatch, 0, NULL)
      (
      Select CheckpointOffset = Cur.LastfileOffsetInBatch Where Cur.LastfileOffsetInBatch IS NOT NULL
      UNION ALL
      Select CheckpointOffset = 0
      Where Cur.LastfileOffsetInBatch IS NULL And EmptyCompletedFile = 1
      ) as CheckpointOffset

    BEGIN TRANSACTION -- Commit the audit data and its checkpoint together.

    -- When no new events remain and a successor exists,
    -- record it against the previously processed buffer because CurrentOrNewerfileOffset stays the same.
    Update Tx
    Set Tx.NextEvFileName = T.NextEvFileName
    From
      #CurrentFileWithUnreadEventsAndNextFile as T
      JOIN
      Dbo.ExtEvProcessedChkPoint as Tx
      ON Tx.evFileName = T.evFileName
      And Tx.OfBufferOffset = T.CurrentOrNewerfileOffset
    Where T.fileOffsetNextEvents IS NULL
      And T.NextEvFileName IS NOT NULL

    -- Keep a copy of the source events when diagnostics are enabled.
    declare @SeqImport BigInt
    Set @SeqImport = Next Value For dbo.SeqImport

    Insert into dbo.TraceDataModel -- Insert rows only when dbo.ModeDebug() returns 1.
    Select *
    From
      -- Use the same import sequence number for every event in the batch.
      (Select SeqImport=@SeqImport Where dbo.ModeDebug()=1) as SeqImport
      CROSS JOIN #Tmp


    -- Load login events before matching SQL statements to their connections.
    Insert Into Dbo.ConnectionsHistory
      (LoginName, Session_id, LoginTime, client_net_address, client_app_name, SessionStartTime,  Event_Sequence)
    Select Distinct J.LoginName, J.Session_id, J.LoginTime, J.client_net_address , J.client_app_name, J.SessionStartTime, Tmp.Event_Sequence
    From
      (Select * from #Tmp as Tmp Where Tmp.event_name = 'user_event') as Tmp
      CROSS APPLY dbo.ExtractConnectionInfoFromEvents (Tmp.Event_Data, Tmp.EvFileName) as J
      -- A single consumer processes this source. Skip login events already recorded
      -- for the same session ID, XE run and event sequence.
    Where
      Not Exists
      (
      Select *
      From Dbo.ConnectionsHistory CE
      Where
            CE.Session_id = J.Session_id
        And CE.SessionStartTime = J.SessionStartTime
        And CE.event_sequence = Tmp.Event_Sequence
      )
    --select * from Dbo.ConnectionsHistory order by Session_id, SessionStartTime, event_sequence, loginTime

    -- Record the batch checkpoint or mark a completed empty file for cleanup.
    Insert into dbo.ExtEvProcessedChkPoint (evFileName, OfBufferOffset, fileCreateTime, NextEvFileName)
    Select
      Cur.evFileName, Cur.CheckpointOffset, Cur.fileCreateTime, Cur.NextEvFileName
    From
      #CurrentFileWithUnreadEventsAndNextFile as Cur
    Where Cur.CheckpointOffset IS NOT NULL
      And Not Exists
      (
      Select *
      From dbo.ExtEvProcessedChkPoint ES
      Where Es.evFileName = Cur.evFileName
        And Es.OfBufferOffset = Cur.CheckpointOffset
      )
    -- Select * From dbo.ExtEvProcessedChkPoint order by ChkPointTime desc

    -- Do not replay the previous message when this batch has no new checkpoint.
    Declare @TrcForProfiler Nvarchar(max)
    Set @TrcForProfiler = NULL
    Select @TrcForProfiler = dbo.MakeTraceInProfiler(
        'File: ' + Cur.evFileName + ' / CheckpointOffset: ' + Cast(Cur.CheckpointOffset as nvarchar(27)))
    From #CurrentFileWithUnreadEventsAndNextFile as Cur
    Where Cur.CheckpointOffset IS NOT NULL
    If @TrcForProfiler IS NOT NULL
      Exec (@TrcForProfiler)

    -- Combine SQL statements and execution statistics with connection details.
    -- Login events consume sequence numbers but do not appear as statements in FullAudit.
    Insert into dbo.FullAudit
    (
      server_principal_name
    , session_id
    , event_time
    , SessionStartTime
    , event_sequence
    , database_name
    , Client_net_address
    , client_app_name
      --, sql_batch
      --, line_number
    , statement
    , DurMicroSec
    , cpu_time
    , physical_reads
    , Logical_reads
    , Writes
    , Row_Count
    )
    SELECT
      R.server_principal_name
    , R.session_id
    , R.event_time
    , R.SessionStartTime
    , R.event_sequence
    , RC.database_name
    , Client_net_address.Client_net_address
    , client_app_name.client_app_name
    , R.statement
      --, sql_batch
      --, line_number
    , R.DurMicroSec
    , R.cpu_time
    , R.physical_reads
    , R.Logical_reads
    , R.Writes
    , R.Row_Count
    From
      (
      Select
        server_principal_name = Tmp.event_data.value('(event/action[@name="server_principal_name"]/value)[1]', 'varchar(50)')
      , session_id = Tmp.event_data.value('(event/action[@name="session_id"]/value)[1]', 'int')
      , Stable.SessionStartTime
      , Tmp.event_time
      , Tmp.Event_Sequence
      , database_name = Tmp.event_data.value('(event/action[@name="database_name"]/value)[1]', 'varchar(50)')
      -- See the optional module tracing example below.
      --, line_number = Tmp.event_data.value('(event/data[@name="line_number"]/value)[1]', 'int')
      , statement = Tmp.event_data.value('(event/data[@name="statement"]/value)[1]', 'nvarchar(max)')
      , DurMicroSec = Tmp.event_data.value('(event/data[@name="duration"]/value)[1]', 'bigint')
      , cpu_time = Tmp.event_data.value('(event/data[@name="cpu_time"]/value)[1]', 'bigint')
      , logical_reads = Tmp.event_data.value('(event/data[@name="logical_reads"]/value)[1]', 'bigint')
      , writes = Tmp.event_data.value('(event/data[@name="writes"]/value)[1]', 'bigint')
      , row_count = Tmp.event_data.value('(event/data[@name="row_count"]/value)[1]', 'bigint')
      , physical_reads = Tmp.event_data.value('(event/data[@name="physical_reads"]/value)[1]', 'bigint')
      From
        -- Connection events have already been processed into ConnectionsHistory.
        (Select * from #Tmp as Tmp Where Tmp.event_name <> 'user_event') as Tmp
        -- Include the XE run reference when matching reused session IDs and sequence numbers.
        CROSS JOIN #CurrentFileWithUnreadEventsAndNextFile as C
        JOIN Dbo.SessionStartTime as Stable
        ON Stable.EvFileName = C.EvFileName
      ) as R
      CROSS APPLY (Select Database_Name=ISNULL(R.database_name, 'nom de base de données absent')) as RC
      --
      -- SQL Server can reuse a session ID after a disconnect. Find the most recent
      -- login preceding this statement for the same session ID. Compare XE runs first
      -- because event_sequence restarts at 1. A connection can span multiple XE runs.
      -- OUTER APPLY preserves the statement even when no login was captured.

      OUTER APPLY
      (
      Select TOP 1 Hc.client_app_name, Hc.Client_net_address
      From dbo.ConnectionsHistory as Hc
      Where
          Hc.session_id = R.session_id -- Match the session ID on the producer.
          -- Exclude logins from later XE runs.
      And Hc.SessionStartTime <= R.SessionStartTime
          -- Within the same run, only earlier sequence numbers qualify.
      And (Hc.event_Sequence < R.event_Sequence OR Hc.SessionStartTime < R.SessionStartTime)
      -- Prefer the latest eligible run, then the latest login in that run.
      Order by Session_id, SessionStartTime desc, event_Sequence desc
      ) Hc
      -- A source session_id cannot be resolved using the CONSUMER connection DMVs.
      -- TODO(SPLIT): review how to report source connections predating capture.
      CROSS APPLY (Select client_app_name = COALESCE(Hc.client_app_name, N'Connection not captured in XEL')) as client_app_name
      CROSS APPLY (Select client_net_address = COALESCE(Hc.client_net_address, N'Connection not captured in XEL')) as client_net_Address
    Where
      -- When replaying a file, skip statements whose timestamp, XE run and sequence
      -- already match an audit row.
      Not Exists
      (
      Select *
      From dbo.FullAudit AC
      Where AC.event_time = R.event_time
        AND AC.SessionStartTime = R.SessionStartTime
        And AC.event_sequence = R.event_Sequence
      )

    /* ======================================================================================
    Optional module tracing example. If line numbers and sql_text are captured,
    extract the full batch text only for the first line of a module.

    OUTER APPLY
    (
    Select Sql_batch= ev.event_data.value('(event/action[@name="sql_text"]/value)[1]', 'nvarchar(max)')
    Where line_number = 1
    ) as Sql_Batch
    */

    -- After matching the statements in this batch, retain only the latest login
    -- for each session ID within each XE run. This limits the history kept for reused IDs.


    -- Select * From Dbo.ConnectionsHistory as C Order by Session_id, SessionStartTime, event_sequence
    Delete C
    From
      (
      Select
        Session_id
      , SessionStartTime
      , event_sequence
      -- Rank the latest login first within each session ID and XE run.
      , SessionIdInstance = ROW_NUMBER() Over (Partition By Session_id, SessionStartTime Order by event_Sequence Desc)
      From Dbo.ConnectionsHistory
      ) as Ord
      JOIN
      Dbo.ConnectionsHistory as C
      ON  Ord.SessionIdInstance > 1 -- Remove earlier logins in the same group.
      And C.Session_Id = Ord.Session_id
      And C.SessionStartTime = Ord.SessionStartTime
      And C.event_Sequence = Ord.event_sequence

    -- Purge expired audit rows in batches of at most 100,000 to limit the work per pass.
    -- Compare offset-aware timestamps with an offset-aware cutoff (elapsed days).


    /***** Modifs a faire: Ici demain et que BD hier existe pas cibler bornes des données d'hier par
    creer la BD et sa table FullAudit et ses index
    ajuster la vue
    SessionStartTime et Sequence (debut et fin)
    Puis faire delete avec output vers cette table
    Pis

DROP TABLE IF EXISTS #CheckDb;

CREATE TABLE #CheckDb
(
  [Error]       int,
  [Level]       int,
  [State]       int,
  MessageText   nvarchar(4000),
  RepairLevel   nvarchar(4000),
  [Status]      int,
  DbId          int,
  DbFragId      int,
  ObjectId      int,
  IndexId       int,
  PartitionId   bigint,
  AllocUnitId   bigint,
  RidDbId       int,
  RidPruId      int,
  [File]        int,
  Page          int,
  Slot          int,
  RefDbId       int,
  RefPruId      int,
  RefFile       int,
  RefPage       int,
  RefSlot       int,
  Allocation    int
);
Begin try
  Declare @Sql nvarchar(max)
  Select @Sql=Sql
  From
    (Select r0='DBCC CHECKDB (''#Db#'') WITH TABLERESULTS, ALL_ERRORMSGS, NO_INFOMSGS') as Tmp
    Cross Apply (Select BackupPath=CONVERT(nvarchar(4000), SERVERPROPERTY('InstanceDefaultBackupPath'))) as BackupPath
    Cross Apply (Select r1=Replace(r0, '#Db#', Db_Name())) as r1
    Cross Apply (Select Sql=Replace(r1, '#BackupPath#', BackupPath)) as r2
  Exec (@Sql)

  Select @Sql=Sql
  From
    (Select r0='Backup Database #Db# To Disk ''#BackupPath#\#Db#.Bak''') as Tmp
    Cross Apply (Select BackupPath=CONVERT(nvarchar(4000), SERVERPROPERTY('InstanceDefaultBackupPath'))) as BackupPath
    Cross Apply (Select r1=Replace(r0, '#Db#', Db_Name())) as r1
    Cross Apply (Select Sql=Replace(r1, '#BackupPath#', BackupPath)) as r2
  Exec (@Sql)
End Try
Begin Catch
End Catch
    */


    Delete TOP (100000) Tx
    From
      dbo.EnumsAndOptions as E
      Cross Join dbo.FullAudit as Tx
    Where Tx.event_time < DATEADD(dd, -E.RetentionPeriodDays, SYSDATETIMEOFFSET())

    -- Remove expired connection history from older XE runs.
    -- The separate LoginTime filter below also applies to the latest run.
    Delete C
    From
      dbo.EnumsAndOptions as E
      Cross Join
      (
      Select *, SessionHistoryRank=DENSE_RANK() Over (Order By SessionStartTime Desc)
      From
        Dbo.ConnectionsHistory
      ) as C
    Where SessionHistoryRank > 1
      And C.SessionStartTime < DATEADD(dd, -E.RetentionPeriodDays, SYSDATETIMEOFFSET())

    Delete Tx
    From
      dbo.EnumsAndOptions as E
      Cross Join dbo.ProcessAuditLog as Tx
    Where Tx.MsgDate < DATEADD(dd, -E.RetentionPeriodDays, getdate())

    Delete Cn
    From
      dbo.EnumsAndOptions as E
      Cross Join Dbo.ConnectionsHistory as Cn
    Where Cn.LoginTime < DATEADD(dd, -E.RetentionPeriodDays, SYSDATETIMEOFFSET())

    -- Validate the same checkpoint that was used for the insert.
    Update E
    Set E.NextEvFileName = Cur.NextEvFileName
      , E.Committed = 1
    From
      #CurrentFileWithUnreadEventsAndNextFile as Cur
      JOIN
      dbo.ExtEvProcessedChkPoint as E
      ON E.evFileName = Cur.evFileName And E.OfBufferOffset = Cur.CheckpointOffset

    COMMIT -- Make the audit rows and checkpoint durable together.

    -- The next pass retries cleanup for committed files with a known successor.


  End -- End of the main processing loop.

  End Try
  Begin Catch
    Declare @ProcessAuditLog table  (msg Nvarchar(4000) NULL)
    Insert into @ProcessAuditLog -- Keep the formatted error in a table variable so it survives the rollback.
    Select 'Error from dbo.CompleteQueryAuditWithConnectionInfo '+nchar(13)+nchar(10)+Fmt.ErrMsg
    From
      (Select ErrMsgTemplate From Dbo.EnumsAndOptions) as E
      CROSS APPLY dbo.FormatRunTimeMsg (E.ErrMsgTemplate, ERROR_NUMBER (), ERROR_SEVERITY(), ERROR_STATE(), ERROR_LINE(), ERROR_PROCEDURE (), ERROR_MESSAGE ()) as Fmt

    IF @@TRANCOUNT > 0
    BEGIN
       ROLLBACK TRANSACTION;
    END

    -- Leave the producer capture running when the consumer fails.
  End Catch

  Declare @Msg nvarchar(4000)
  Select @Msg = msg From @ProcessAuditLog

  Insert into dbo.ProcessAuditLog (msg) values (@Msg)
  EXEC dbo.SendEmail @Msg
  RAISERROR(@Msg,16,1) WITH Log -- Also report the error in the SQL Server error log.

End -- dbo.CompleteQueryAuditWithConnectionInfo
go
Create or Alter Function dbo.HostMostUsedByLoginName(@LoginName sysname = 'SomeOne')
Returns Table
as
Return
Select Top 1 LoginName, client_net_address -- Return one address if multiple addresses tie for the highest count.
From
  (
  Select
    LoginName
  , client_net_address
  , nbOcc_Client_net_address
  , plusFrequent=MAX(nbOcc_Client_net_address) Over (Partition by LoginName)
  From
    ( -- Count occurrences of each address in the recent login sample.
    Select LoginName, client_net_address, nbOcc_Client_net_address=count(*) Over (Partition by LoginName, client_net_address)
    From
      (Select PrmUtil=@LoginName) as P
      CROSS APPLY
      (
      Select Top 10 LoginName, client_net_address, LoginTime
      FROM dbo.ConnectionsHistory
      Where LoginName=P.PrmUtil
      Order By LoginName, LoginTime Desc
      ) As DixDerniersPostesParLoginName
    ) as DecompteOrdis
  ) as LigneFreq
Where nbOcc_Client_net_address=plusFrequent
go
-- Create the consumer job and its schedules.
IF SERVERPROPERTY('EngineEdition') = 4 RETURN; -- Express
Begin Try

  BEGIN TRANSACTION;

  DECLARE @ReturnCode INT = 0
  DECLARE @jobId BINARY(16)
  Declare @DeploymentName sysName
Declare @AutoStartSchedule sysname = DB_NAME() + N'AutoStart'
Declare @AutoRestartSchedule sysname = DB_NAME() + N'AutoRestart'
  Declare @context sysname
  Declare @OperatorName sysname = DB_NAME() + N'_Operator'
  Select @DeploymentName = DB_NAME()
  Select @jobId = job_id From msdb.dbo.sysjobs where name =@DeploymentName

  If @jobId IS NOT NULL
  Begin
    Set @context = 'delete la job'
    EXEC @ReturnCode =  msdb.dbo.sp_delete_job @job_name=@DeploymentName
    IF (@ReturnCode <> 0) Raiserror ('Return code %d frommsdb.dbo.sp_delete_schedule ',11,1,@returnCode)

    If exists (Select * From msdb.dbo.sysjobschedules where job_id=@jobId)
    Begin
      EXEC msdb.dbo.sp_detach_schedule @job_name = @DeploymentName, @schedule_name = @AutoRestartSchedule;
      Exec @ReturnCode =  msdb.dbo.sp_delete_schedule @schedule_name = @AutoStartSchedule
      IF (@ReturnCode <> 0) Raiserror ('Return code %d frommsdb.dbo.sp_delete_schedule ',11,1,@returnCode)
    End
  End

  Set @context = 'ajout de la job'
  Set @jobId = NULL
  EXEC @ReturnCode =  msdb.dbo.sp_add_job
    @job_name=@DeploymentName,
		  @enabled=0,
		  @notify_level_eventlog=0,
		  @notify_level_email=0,
		  @notify_level_netsend=0,
		  @notify_level_page=0,
		  @delete_level=0,
		  @description=N'No description available.',
		  @category_name=N'Data Collector',
		  @owner_login_name=N'sa',
    @job_id = @jobId OUTPUT
  IF (@ReturnCode <> 0) Raiserror ('Return code %d frommsdb.dbo.sp_add_job ',11,1,@returnCode)

  Set @context = 'ajout du step Run'
  EXEC @ReturnCode = msdb.dbo.sp_add_jobstep @job_id=@jobId, @step_name=N'Run',
		  @step_id=1,
		  @cmdexec_success_code=0,
		  @on_success_action=2, -- Treat an unexpected return from the continuous processing loop as a job failure.
		  @on_success_step_id=0,
		  @on_fail_action=2,
		  @on_fail_step_id=0,
		  @retry_attempts=0,
		  @retry_interval=0,
		  @os_run_priority=0, @subsystem=N'TSQL',
		  @command=
    N'
Begin try
  EXECUTE [dbo].[CompleteQueryAuditWithConnectionInfo]
End Try
Begin catch
  Declare @msg nvarchar(max)
  Select @msg = F.ErrMsg
  From
    dbo.FormatCurrentMsg (NULL) as F
  Print @msg
End catch
',
		  @database_name=@DeploymentName,
		  @flags=4
  IF (@ReturnCode <> 0) Raiserror ('Return code %d frommsdb.dbo.sp_add_job_Step ',11,1,@returnCode)

  Set @context = 'Add schedule for FullQryAuditAutoStart'
  EXEC @ReturnCode = msdb.dbo.sp_add_schedule
    @schedule_name=@AutoStartSchedule,
		  @enabled=1,
		  @freq_type=64,
		  @freq_interval=0,
		  @freq_subday_type=0,
		  @freq_subday_interval=0,
		  @freq_relative_interval=0,
		  @freq_recurrence_factor=0,
		  @active_start_date=20240614,
		  @active_end_date=99991231,
		  @active_start_time=0,
		  @active_end_time=235959
  IF (@ReturnCode <> 0) Raiserror ('Return code %d frommsdb.dbo.sp_add_schedule pour FullQryAuditAutoStart',11,1,@returnCode)

  Set @context = 'Attach schedule for FullQryAuditAutoStart'
  EXEC msdb.dbo.sp_attach_schedule @job_name = @DeploymentName, @schedule_name = @AutoStartSchedule;

  Set @context = 'Add schedule for FullQryAuditAutoRestart'
  EXEC @ReturnCode = msdb.dbo.sp_add_schedule
  @schedule_name=@AutoRestartSchedule,
		@enabled=1,
		@freq_type=4,
		@freq_interval=1,
		@freq_subday_type=4,
		@freq_subday_interval=15,
		@freq_relative_interval=0,
		@freq_recurrence_factor=0,
		@active_start_date=20240831,
		@active_end_date=99991231,
		@active_start_time=0,
		@active_end_time=235959
  IF (@ReturnCode <> 0) Raiserror ('Return code %d frommsdb.dbo.sp_add_schedule pour FullQryAuditAutoRestart',11,1,@returnCode)

  Set @context = 'Attach schedule for FullQryAuditAutoRestart a la job'
  EXEC msdb.dbo.sp_attach_schedule @job_name = @DeploymentName, @schedule_name = @AutoRestartSchedule;

  Set @context = 'Set (local) as job server for the job'
  EXEC @ReturnCode = msdb.dbo.sp_add_jobserver @job_id = @jobId, @server_name = N'(local)'
  IF (@ReturnCode <> 0) Raiserror ('Return code %d frommsdb.dbo.sp_add_jobserver ',11,1,@returnCode)

EXEC msdb.dbo.sp_update_job @job_id=@jobId,
		@notify_level_email=2,
		@notify_level_page=2,
		@notify_email_operator_name=@OperatorName

  -- Review copy: do not start the consumer job automatically.

  COMMIT
End Try
Begin catch
  Declare @msg nvarchar(max)
  Select @msg = @context + nChar(10)+F.ErrMsg
  From
    dbo.FormatCurrentMsg (NULL) as F
  Print 'Error when defining or lauching the job: '+@msg
  ROLLBACK
End catch
GO
-- Map legacy SQL Trace events and columns to Extended Events and actions.
Create or alter view dbo.EquivExEventsVsTrace
as
Select top 99.9999 PERCENT *
From
  (
  SELECT DISTINCT
    tb.trace_event_id
  , EventClass = te.name
  , Package=em.package_name
  , XEventName=em.XE_Event_Name
  , tb.trace_column_id
  , SQLTraceColumn = tc.name
  , ExtendedEventsaction = am.xe_action_name
  FROM
                sys.trace_events         te
      LEFT JOIN sys.trace_xe_event_map   em ON te.trace_event_id  = em.trace_event_id
      LEFT JOIN sys.trace_event_bindings tb ON em.trace_event_id  = tb.trace_event_id
      LEFT JOIN sys.trace_columns        tc ON tb.trace_column_id = tc.trace_column_id
      LEFT JOIN sys.trace_xe_action_map  am ON tc.trace_column_id = am.trace_column_id
  ) as eq
ORDER BY EventClass, SQLTraceColumn
go
create or alter function dbo.findMissingSeq (@diff int) -- Check sequence gaps after a stress test on a fresh installation.
returns table
as
return
select *
From
  (
  select event_sequence, event_time, statement, f, s, bs=isnull(lag(s,1,0) Over (partition by f order by s),'00000')
  from
    dbo.FullAudit
    cross apply (Select F=cast(SUBSTRING(statement,12,3) as int)) as f
    cross apply (select S=cast(SUBSTRING(statement,20,5) as int)) as s
  where statement like 'SELECT Fen=%,Seq=%'
  ) as r
Where S-bs<>@diff -- Use @diff = 1 for consecutive sequence numbers.
go
Select MsgVersion From dbo.version
GO
/* -- Diagnostic queries for manual use.
--SELECT sqlserver_start_time AS ServerRestartTime FROM sys.dm_os_sys_info;
select * from dbo.SessionStartTime
select * from Dbo.ConnectionsHistory order by SessionStartTime desc, Session_id, event_sequence desc
select * from dbo.FullAudit Order by event_time desc
Select * from dbo.ShowLastJobStatus
select event_time, SessionStartTime, event_sequence, Client_net_address,session_id, client_app_name, database_name, statement
from dbo.FullAudit
where Client_net_address like 'Cur%'
Order by event_time desc

Select DateEvent, WeekDay, nbQry=Count(*)
From
  dbo.FullAudit with (nolock)
  CROSS APPLY (Select jour=cast(event_time as date)) as jour
  CROSS APPLY (Select journee=datename(dw, jour)) as journee
Group by jour, journee
*/
