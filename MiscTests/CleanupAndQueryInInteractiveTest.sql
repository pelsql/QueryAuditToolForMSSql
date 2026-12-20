dbo.CompleteQueryAuditWithConnectionInfo

Select *
FROM 
  sys.fn_xe_file_target_read_file('\\mauricesql\FullQryAudit_mauricesql_SQL2K19\FullQryAudit_0_134412418629580000.xel', NULL, NULL, NULL) as F
  CROSS APPLY (SELECT CAST(event_data AS XML) AS event_data) AS xEvents
  CROSS APPLY (Select event_name = xEvents.event_data.value('(event/@name)[1]', 'varchar(50)')) as Event_name
  CROSS APPLY (Select Event_Sequence = xEvents.event_data.value('(event/action[@name="event_sequence"]/value)[1]', 'bigint')) as Event_Sequence

/*
Delete From dbo.TraceDataModel
Delete FROM dbo.ConnectionsHistory 
Delete FROM dbo.ExtEvProcessedChkPoint
Delete from dbo.FullAudit
Delete from dbo.ProcessAuditLog
Delete from dbo.SessionStartTime 
Delete from dbo.TraceDataModel
*/

Select * From dbo.TraceDataModel
select * FROM dbo.ConnectionsHistory 
select * FROM dbo.ExtEvProcessedChkPoint
select * from dbo.FullAudit
select * from dbo.ProcessAuditLog
select * from dbo.SessionStartTime order by evFileName desc
select * from dbo.TraceDataModel
select textdata from dbo.trace where textData like 'Set @x=%' order by eventSequence
--delete from dbo.trace Where duration IS NULL

drop table if exists #tmp
Select eventSequence, textData= convert (nvarchar(max), TextData)
into #tmp
from [dbo].[trcProfiler] where textdata like '%set @x=%'
Select f, D.FileCreationTimeFromNameUtc, D.FileCreationTimeFromNameRegional, FA.SessionStartTime, FA.FirstTime 
  , fa.startEvSeq
from #tmp
  Cross apply (Select r0=replace(textData, 'set @x=''File: ', '')) as ro
  cross apply (Select pos=charindex('.xel /', r0)) as pos
  cross apply (select f=left(r0, pos+4)) as f
  cross apply dbo.ExtractFileCreationTimeFromFileName (f) AS D
  cross apply 
  (
  select FA.SessionStartTime, FirstTime=Min(event_time), startEvSeq=Min(event_sequence)
  From FullAudit FA 
  Where FA.SessionStartTime=D.FileCreationTimeFromNameRegional
  Group by fa.sessionStartTime
  ) as FA 

  -- ici on peut pas se fier au session starttime car getnextEvents n'est pas synchro avec dbo.extrEvProcessed.

  Select full_filesystem_path, Min(ev.Event_Sequence), Extr.FileCreationTimeFromNameRegional, Ev.SessionStartTime   
  From 
    (select rep='\\mauricesql\FullQryAudit_mauricesql_SQL2K19\', MatchFichTrc From EnumsAndOptions) as Rep
    cross apply sys.dm_os_enumerate_filesystem(Rep, MatchFichTrc) as Dir 
    CROSS APPLY dbo.ExtractFileCreationTimeFromFileName(Dir.full_filesystem_path) As Extr
    cross apply dbo.GetNextEvents(dir.full_filesystem_path, null) as Ev
    -- Exclude subdirectories and optionally restrict the result to the requested file.
  Where Dir.parent_directory = rep
    And ISNULL(Extr.prmDirFileN, Dir.full_filesystem_path) = Dir.full_filesystem_path
  group by full_filesystem_path, Extr.FileCreationTimeFromNameRegional, Ev.SessionStartTime 

  


  Select distinct f.SessionStartTime
  From dbo.FullAudit as F
