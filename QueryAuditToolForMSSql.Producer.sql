/*
Producer installation - split from QueryAuditToolForMSSql.sql on 2026-12-01.
Run on the AUDITED instance, with sysadmin rights, after preparing the consumer.
Scope: execution login, LOGON trigger and Extended Events capture only.
No application database or consumer modules are installed on the producer.

Parameters are prepared by Deploy-FullQryAudit.ps1 in tempdb.dbo.ProducerOptions.
The options table is retained so this file can also be executed manually.
The instance-specific local XEL directory must already exist with appropriate Windows permissions.
The launcher derives it as AuditDirectory\FullQryAudit_<normalized sourceServer>\XEL.
Executing this script replaces and starts FullQryAudit on THIS instance.
Run all GO batches on the same connection (temporary tables carry installation state).
*/
/*
FullQryAudit Version 3.0.0 Repository https://github.com/pelsql/QueryAuditToolForMSSql
FullQryAudit audits SQL queries and stores the results in SQL Server.
Author: Maurice Pelchat
License: BSD-3 https://github.com/pelsql/QueryAuditToolForMSSql/blob/main/LICENSE
See the license for the limitations of liability.
*/
-- BEGIN XE DEFINITION
USE master;
GO
SET NOCOUNT ON;
DROP TABLE IF EXISTS #ProducerOptions;
IF OBJECT_ID(N'tempdb.dbo.ProducerOptions', N'U') IS NULL
    THROW 50001, 'Prepare tempdb.dbo.ProducerOptions before running this script.', 1;

-- Copy only the options for this producer. No local audit database is required.
SELECT
    sourceServer, AuditDirectory, XelDirectory, DeploymentName,
    MaxSpaceInGB_ForExEventSessTargetFiles
INTO #ProducerOptions
FROM tempdb.dbo.ProducerOptions
WHERE sourceServer = CONVERT(sysname, SERVERPROPERTY('ServerName'));

IF (SELECT COUNT(*) FROM #ProducerOptions) <> 1
    THROW 50001, 'Exactly one options row must match this producer instance.', 1;

IF EXISTS (SELECT * FROM #ProducerOptions
           WHERE XelDirectory IS NULL OR DeploymentName <> N'FullQryAudit'
              OR MaxSpaceInGB_ForExEventSessTargetFiles <= 0)
    THROW 50002, 'Check the local XEL directory, FullQryAudit session name and XEL capacity.', 1;

IF NOT EXISTS (
    SELECT * FROM #ProducerOptions AS E
    CROSS APPLY sys.dm_os_file_exists(E.XelDirectory) AS F
    WHERE F.file_is_a_directory = 1
)
    THROW 50003, 'The producer local XEL directory does not exist or is inaccessible.', 1;

DROP TABLE IF EXISTS #ProducerActions;
SELECT Actions.*
INTO #ProducerActions
FROM #ProducerOptions AS EC
CROSS APPLY (SELECT TargetFnCreateEvent = EC.XelDirectory + N'\' + EC.DeploymentName + N'.xel') AS TargetFile
CROSS APPLY (SELECT MaxFiles = CONVERT(nvarchar(20), EC.MaxSpaceInGB_ForExEventSessTargetFiles * 1024 / 40)) AS MaxFiles
  CROSS APPLY
  (
  Select
    TplExSessStop=
'If Exists (Select * From Sys.dm_xe_sessions where name = "FullQryAudit")
  ALTER EVENT SESSION FullQryAudit ON SERVER STATE = STOP
Else
  Print "EVENT SESSION FullQryAudit is already stopped, so no attempt to Stop"'
  , TplExSessDrop=
'-- Drop the previous XE session if it exists.
If Exists(Select * From sys.server_event_sessions WHERE name = "FullQryAudit")
  DROP EVENT SESSION FullQryAudit ON SERVER
Else
  Print "EVENT SESSION FullQryAudit does not exists, so no attempt to drop"'
  , TplExSessCreate=
'-- Create FullQryAudit only if the previous session has been removed.
If Exists(Select * From sys.server_event_sessions WHERE name = "FullQryAudit")
Begin
  Print "EVENT SESSION FullQryAudit already exists, so no attempt to create"
  Return
End
CREATE EVENT SESSION FullQryAudit ON SERVER
  ADD EVENT sqlserver.user_event
  (
    ACTION (package0.event_sequence)
    WHERE [sqlserver].[is_system]=(0)
      -- Include non-system sessions above 50, including eligible SQL Server utilities.
      And [sqlserver].[Session_id] > 50
  )
, ADD EVENT sqlserver.rpc_completed
  (
    ACTION
    (
      sqlserver.server_principal_name
    , sqlserver.session_id
    , sqlserver.database_name
    , sqlserver.sql_text
    , package0.event_sequence
    )
    WHERE [sqlserver].[is_system]=(0)
       -- Apply the same session filter to completed RPCs.
      And [sqlserver].[Session_id] > 50
  )
, ADD EVENT sqlserver.sql_statement_completed
  (
    ACTION
    (
      sqlserver.server_principal_name
    , sqlserver.session_id
    , sqlserver.database_name
    , sqlserver.sql_text
    , package0.event_sequence
    )
    WHERE [sqlserver].[is_system]=(0)
       -- Apply the same session filter to completed statements.
      And [sqlserver].[Session_id] > 50
  )
ADD TARGET package0.asynchronous_file_target(
SET
  filename = "#TargetFnCreateEvent#"
, max_file_size = (40) -- Maximum target file size in MB.
-- Divide the configured space budget in MB by 40 to set the rollover limit.
-- The consumer normally deletes completed files before this limit is reached.
, max_rollover_files = (#MaxFiles#)
)
WITH
  (
    MAX_MEMORY=40MB
  , EVENT_RETENTION_MODE=ALLOW_SINGLE_EVENT_LOSS
  , MAX_DISPATCH_LATENCY=15 SECONDS
  , MAX_EVENT_SIZE=40MB
  , MEMORY_PARTITION_MODE=NONE
  , TRACK_CAUSALITY=OFF
  , STARTUP_STATE=ON -- Start automatically at SQL Server startup; creation alone does not start the session.
  )'
  , TplExSessStart =
'
If Not Exists (Select * From Sys.dm_xe_sessions where name = "FullQryAudit")
Begin
  ALTER EVENT SESSION FullQryAudit ON SERVER STATE = START
  Waitfor Delay "00:00:05"
End
Else
  Print "Session FullQryAudit is already started, so no attempt to start"
'
  ) As tpl
  CROSS APPLY
  (
  Select [StopExtendedSession], [DropExtendedSession], [CreateExtendedSession], [StartExtendedSession]
  From
    (
    Select Action, Sql
    From
      (Select
         StopES='StopExtendedSession'
       , DropES='DropExtendedSession'
       , CreateES='CreateExtendedSession'
       , StartES='StartExtendedSession'
       ) as TagAct
      Cross Apply
      (
      Values (StopES, tpl.TplExSessStop)
           , (DropES, tpl.TplExSessDrop)
           , (CreateES, tpl.TplExSessCreate)
           , (StartES, tpl.TplExSessStart)
      ) as Tp (action, tp)
      Cross Apply (Select r1=REPLACE(REPLACE(tp, CHAR(34), CHAR(39)), '#TargetFnCreateEvent#', REPLACE(TargetFnCreateEvent, CHAR(39), CHAR(39)+CHAR(39))) ) as r1
      Cross Apply (Select Sql=REPLACE(r1, '#MaxFiles#', MaxFiles)) as Sql
    ) as ActionRows
  PIVOT (Max(Sql) For Action IN ([StopExtendedSession], [DropExtendedSession], [CreateExtendedSession], [StartExtendedSession])) as PivotTable
  ) as Actions;
GO
-- END XE DEFINITION
DROP TRIGGER IF EXISTS LogonFullQryAuditTrigger ON ALL SERVER;
-- No audit database user is needed on the producer.
GO
IF SUSER_SID('FullQryAuditUser') IS NOT NULL
    DROP LOGIN FullQryAuditUser;
GO
declare @unknownPwd nvarchar(100) = convert(nvarchar(400), HASHBYTES('SHA1', convert(nvarchar(100),newid())), 2)
Exec
(
'
create login FullQryAuditUser
With Password = '''+@unknownPwd+'''
   , DEFAULT_DATABASE = Tempdb, DEFAULT_LANGUAGE=US_ENGLISH
   , CHECK_EXPIRATION = OFF, CHECK_POLICY = OFF
'
)
Exec -- Limit the database context change to this dynamic batch.
(
'
Use master
-- Disable direct sign-in while allowing the trigger to impersonate this login.
ALTER LOGIN FullQryAuditUser DISABLE;

-- Grant the trigger execution account membership in the sysadmin server role.
ALTER SERVER ROLE sysadmin
  ADD MEMBER FullQryAuditUser;
'
)
GO
-- BEGIN XE APPLY
Declare @Sql nvarchar(max)
Select @Sql=[StopExtendedSession] From #ProducerActions
Print @Sql
Exec (@Sql)

Select @Sql=[DropExtendedSession] From #ProducerActions
Print @Sql
Exec (@Sql)

Select @Sql=[CreateExtendedSession] From #ProducerActions
Print @Sql
Exec (@Sql)

IF OBJECT_ID(N'tempdb..#PrepareXEOnly', N'U') IS NULL
BEGIN
  Select @Sql=[StartExtendedSession] From #ProducerActions
  Print @Sql
  Exec (@Sql)
END
go
Drop table if Exists #ProducerOptions
-- END XE APPLY
GO
-- Emit all existing logins before enabling LOGON. Otherwise a stale snapshot
-- could follow a new login on a reused SPID and win the consumer's sequence lookup.
-- The XE filter sees the emitting session. The JSON identifies the actual client.
IF @@SPID <= 50 OR NOT EXISTS (SELECT 1 FROM sys.dm_xe_sessions WHERE name = N'FullQryAudit')
  THROW 50002, 'Initial LoginTrace collection requires active FullQryAudit and a user SPID above 50.', 1;

DECLARE @InitialLogin varbinary(8000), @EventResult int;
DECLARE InitialLogins CURSOR LOCAL STATIC READ_ONLY FOR
  SELECT CONVERT(varbinary(8000), Payload.JEventData)
  FROM sys.dm_exec_sessions AS S
  LEFT JOIN sys.dm_exec_connections AS C
    ON C.session_id = S.session_id
   AND C.parent_connection_id IS NULL -- Ignore additional MARS connections.
  -- The producer reports login_time as local wall time without an offset.
  CROSS APPLY (Select LoginTime = S.login_time AT TIME ZONE 'Eastern Standard Time') AS Regional
  CROSS APPLY
  (
    SELECT JEventData =
    (
      SELECT LoginName = S.original_login_name
           , Regional.LoginTime
           , spid = S.session_id
           , C.client_net_address
           , client_app_name = S.program_name
      FOR JSON PATH
    )
  ) AS Payload
  WHERE S.is_user_process = 1 AND S.session_id > 50
    AND S.login_time <> '19000101'; -- Authentication is not yet complete.

OPEN InitialLogins;
FETCH NEXT FROM InitialLogins INTO @InitialLogin;
WHILE @@FETCH_STATUS = 0
BEGIN
  EXEC @EventResult = sys.sp_trace_generateevent
    @eventid = 82, @userinfo = N'LoginTrace', @userdata = @InitialLogin;
  IF @EventResult <> 0
    THROW 50003, 'Failed to emit an initial LoginTrace event.', 1;
  FETCH NEXT FROM InitialLogins INTO @InitialLogin;
END
CLOSE InitialLogins;
DEALLOCATE InitialLogins;
GO
-----------------------------------------------------------------------------------------------------------------
-- Capture the login name, client address and application name at LOGON.
-- Emit a LoginTrace user event so the consumer can associate the connection
-- with subsequent SQL events using the session ID and XE event sequence.
-----------------------------------------------------------------------------------------------------------------
CREATE or Alter TRIGGER LogonFullQryAuditTrigger
ON ALL SERVER WITH EXECUTE AS 'FullQryAuditUser'
FOR LOGON
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT OFF;
  -- Keep the LOGON path independent of application tables and modules.
  -- A missing application object could otherwise interfere with client connections.
  DECLARE @JEventDataBinary Varbinary(8000);
  Begin Try
    Select @JEventDataBinary = JEventDataBinary
    From
      (Select EventData=EVENTDATA()) as EventData
      CROSS APPLY (Select Spid=EventData.value('(/EVENT_INSTANCE/SPID)[1]', 'INT')) as Evi
      -- Allow up to 48 characters for the client address, including IPv6 addresses.
      CROSS APPLY (Select client_net_address=EventData.value('(/EVENT_INSTANCE/ClientHost)[1]', 'NVARCHAR(48)')) as A
      LEFT JOIN (select * from master.sys.dm_exec_sessions) as S
      ON S.session_id = Evi.Spid And S.is_user_process=1
      CROSS APPLY
      (
      Select -- Serialize the connection details as JSON for the consumer.
        JEventData=
        (
        Select
          LoginName=ORIGINAL_LOGIN()
        , LoginTime=SYSDATETIMEOFFSET() AT TIME ZONE 'Eastern Standard Time' -- Preserve the instant and regional UTC offset in JSON.
        , Evi.spid
        , A.client_net_address
        , client_app_name = S.program_name
        For Json PATH
        )
      ) as JEventData
      CROSS APPLY (Select JEventDataBinary=CAST(JEventData as Varbinary(8000))) as JEventDataBinary
      -- Return no row if the FullQryAudit session is inactive.
      CROSS APPLY (Select XESessionIsThere=1 Where Exists (Select * From sys.dm_xe_sessions Where Name = N'FullQryAudit')) as XESessionIsThere

    -- Emit user event 82 only when the preceding query produced a payload.
    If @@ROWCOUNT > 0
      EXEC sp_trace_generateevent @eventid = 82, @userinfo = N'LoginTrace', @UserData=@JEventDataBinary

  End Try
  Begin Catch
    -- A rollback could discard a table entry written by the trigger.
    -- Format the error locally and print it to the SQL Server error log.
    Declare @msg nvarchar(4000)
    Select @msg = 'Error in Logon trigger: LogonFullQryAuditTrigger'+nchar(10)+ErrMsg
    From
      (Select ErrorMsgFormatTemplate=
'----------------------------------------------------------------------------------
Error in Logon trigger: LogonFullQryAuditTrigger
Msg: #ErrMessage#
Error: #ErrNumber# Severity: #ErrSeverity# State: #ErrState##atPos#
-----------------------------------------------------------------------------------')
      as ErrorMsgFormatTemplate
      CROSS APPLY (Select ErrMessage=error_message()) as ErrMessage
      CROSS APPLY (SeLect ErrNumber=error_number()) as ErrNumber
      CROSS APPLY (SeLect ErrSeverity=error_severity()) as ErrSeverity
      CROSS APPLY (SeLect ErrState=error_state()) as ErrState
      CROSS APPLY (SeLect ErrLine=error_line()) as ErrLine
      CROSS APPLY (SeLect ErrProcedure=error_procedure()) as vStdErrProcedure
      Cross Apply (Select FmtErrMsg0=Replace(ErrorMsgFormatTemplate, '#ErrMessage#', ErrMessage) ) as FmtStdErrMsg0
      Cross Apply (Select FmtErrMsg1=Replace(FmtErrMsg0, '#ErrNumber#', CAST(ErrNumber as nvarchar)) ) as FmtErrMsg1
      Cross Apply (Select FmtErrMsg2=Replace(FmtErrMsg1, '#ErrSeverity#', CAST(ErrSeverity as nvarchar)) ) as FmtErrMsg2
      Cross Apply (Select FmtErrMsg3=Replace(FmtErrMsg2, '#ErrState#', CAST(ErrState as nvarchar)) ) as FmtErrMsg3
      Cross Apply (Select AtPos0=ISNULL(' at Line:'+CAST(ErrLine as nvarchar), '') ) as vAtPos0
      Cross Apply (Select AtPos=atPos0+ISNULL(' in Sql Module:'+ErrProcedure,'')) as atPos
      Cross Apply (Select ErrMsg=Replace(FmtErrMsg3, '#atPos#', atPos) ) as FmtErrMsg
    Print @Msg
    IF XACT_STATE() = 1
      Exec ('DISABLE TRIGGER LogonFullQryAuditTrigger ON ALL Server')

    --Exec dbo.SendEmail @Msg='FullQryAudit: Logon trigger detected an error during execution and has automatically disabled itself.'
  End Catch
END;
GO
