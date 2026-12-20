-- Isolated regression test: no XEL access, persistent writes or file deletion.
-- Exercises the same nested INSERT OUTPUT loading block as the consumer.
SET NOCOUNT ON;
DROP TABLE IF EXISTS #TestEvents, #Tmp, #CurrentFileWithUnreadEventsAndNextFile;
CREATE TABLE #TestEvents
(
  fileOffsetNextEvents bigint NULL, event_name varchar(50) NULL,
  Event_Sequence bigint NULL, event_time datetimeoffset(7) NULL, event_data xml NULL,
  fileCreateTime datetimeoffset(7) NULL, EvFileName nvarchar(260) NULL,
  fileCreateTimeRegional datetimeoffset(7) NULL, CurrentOrNewerfileOffset bigint NULL,
  NextEvFileName nvarchar(260) NULL, SessionStartTime datetimeoffset(7) NULL
);
-- Match the function's final projection, including numbering of tracking rows.
SELECT TOP (0) Ev.*
INTO #Tmp
FROM
  (SELECT E.*, BatchRowNumber=ROW_NUMBER() OVER (ORDER BY (SELECT NULL))
        , LastfileOffsetInBatch=MAX(E.fileOffsetNextEvents) OVER (PARTITION BY NULL)
   FROM #TestEvents as E) as Ev;
-- Only the captured batch row carries the checkpoint calculated by the caller.
SELECT TOP (0) *, CheckpointOffset=CONVERT(bigint,NULL)
INTO #CurrentFileWithUnreadEventsAndNextFile FROM #Tmp;

DECLARE @Scenario int=1;
WHILE @Scenario <= 5
BEGIN
  TRUNCATE TABLE #TestEvents;
  -- 1: full batch, including a valid zero offset and a shared buffer.
  IF @Scenario=1
    INSERT INTO #TestEvents (EvFileName,fileOffsetNextEvents,CurrentOrNewerfileOffset,Event_Sequence)
    VALUES (N'F1',0,0,1),(N'F1',512,512,2),(N'F1',512,512,3);
  -- 2: no selected file; 3: empty original file with successor;
  -- 4: exhausted checkpointed file with successor; 5: empty active file, wait.
  IF @Scenario IN (3,4,5)
    INSERT INTO #TestEvents (EvFileName,CurrentOrNewerfileOffset,NextEvFileName)
    VALUES (N'F1',CASE WHEN @Scenario=4 THEN 420 END,
      CASE WHEN @Scenario IN (3,4) THEN N'F2' END);
  UPDATE #TestEvents SET
    fileCreateTime='2026-12-08T20:06:53.966',
    fileCreateTimeRegional='2026-12-08T15:06:53.966-05:00',
    SessionStartTime='2026-12-08T15:06:53.966-05:00';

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
      From (SELECT E.*, BatchRowNumber=ROW_NUMBER() OVER (ORDER BY (SELECT NULL))
                 , LastfileOffsetInBatch=MAX(E.fileOffsetNextEvents) OVER (PARTITION BY NULL)
            FROM #TestEvents as E) as Ev
      ) as Loaded
    Where Loaded.BatchRowNumber = 1
    Option (maxDop 1);

    -- The tracking row is not an event. Its metadata remains available for waiting,
    -- completing an empty file and linking a successor to an existing checkpoint.
    Delete From #Tmp Where fileOffsetNextEvents IS NULL


  IF (SELECT COUNT(*) FROM #Tmp) <> CASE WHEN @Scenario=1 THEN 3 ELSE 0 END
    THROW 51000, 'The complete event batch was not preserved, or a tracking row remains.', 1;
  IF (SELECT COUNT(*) FROM #CurrentFileWithUnreadEventsAndNextFile) <> CASE WHEN @Scenario=2 THEN 0 ELSE 1 END
    THROW 51001, 'Expected one metadata row per selected file.', 1;
  IF @Scenario=1 AND NOT EXISTS
    (SELECT * FROM #CurrentFileWithUnreadEventsAndNextFile WHERE LastfileOffsetInBatch=512)
    THROW 51002, 'The batch maximum offset was lost.', 1;
  IF EXISTS (SELECT * FROM #Tmp WHERE LastfileOffsetInBatch IS NULL OR LastfileOffsetInBatch<>512)
    THROW 51008, 'The batch maximum must be shared by every event.', 1;
  IF @Scenario>1 AND EXISTS
    (SELECT * FROM #CurrentFileWithUnreadEventsAndNextFile WHERE LastfileOffsetInBatch IS NOT NULL)
    THROW 51009, 'An empty read has no new maximum offset.', 1;
  IF @Scenario=4 AND NOT EXISTS
    (SELECT * FROM #CurrentFileWithUnreadEventsAndNextFile
     WHERE CurrentOrNewerfileOffset=420 AND fileOffsetNextEvents IS NULL AND NextEvFileName=N'F2')
    THROW 51003, 'The exhausted file checkpoint metadata was lost.', 1;
  IF @Scenario=3 AND NOT EXISTS
    (SELECT * FROM #CurrentFileWithUnreadEventsAndNextFile
     WHERE CurrentOrNewerfileOffset IS NULL AND fileOffsetNextEvents IS NULL AND NextEvFileName=N'F2')
    THROW 51004, 'The originally empty file metadata was lost.', 1;
  IF @Scenario=5 AND NOT EXISTS
    (SELECT * FROM #CurrentFileWithUnreadEventsAndNextFile
     WHERE fileOffsetNextEvents IS NULL AND NextEvFileName IS NULL)
    THROW 51005, 'The waiting condition was lost.', 1;
  IF EXISTS (SELECT * FROM #CurrentFileWithUnreadEventsAndNextFile WHERE CheckpointOffset IS NOT NULL)
    THROW 51006, 'The captured checkpoint must be initialized to NULL.', 1;
  IF EXISTS (SELECT * FROM #CurrentFileWithUnreadEventsAndNextFile WHERE BatchRowNumber<>1)
    THROW 51007, 'The captured row must be numbered 1.', 1;
  PRINT CONCAT('Scenario ',@Scenario,': OK');
  SET @Scenario+=1;
END;
DROP TABLE #TestEvents, #Tmp, #CurrentFileWithUnreadEventsAndNextFile;
