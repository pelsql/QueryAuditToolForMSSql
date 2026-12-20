-- Isolated test of the consumer's file reference writes. No XEL access.
SET NOCOUNT ON;
CREATE TABLE #SST (EvFileName nvarchar(260), SessionStartTime datetimeoffset(7));
CREATE TABLE #CurrentFileWithUnreadEventsAndNextFile
  (EvFileName nvarchar(260), NextEvFileName nvarchar(260), SessionStartTime datetimeoffset(7));
-- The same Eastern clock time occurs twice on the November transition.
DECLARE @R1 datetimeoffset(7) = '2026-11-01T01:30:00.1234567-04:00';
DECLARE @R2 datetimeoffset(7) = '2026-11-01T01:30:00.1234567-05:00';
DECLARE @Restored datetimeoffset(7) = '2026-10-01T01:30:00.1234567-04:00';
DECLARE @Step int = 1;
WHILE @Step <= 5
BEGIN
    TRUNCATE TABLE #CurrentFileWithUnreadEventsAndNextFile;
    -- F301 inherits R1, survives a restore, then sequence 1 establishes R2.
    INSERT #CurrentFileWithUnreadEventsAndNextFile
    SELECT FileName, Successor, ResolvedStart
    FROM (VALUES
      (1, N'F300', N'F301', @R1),
      (2, N'F30',  N'F31',  @Restored),
      (3, N'F31',  N'F301', @Restored),
      (4, N'F301', N'F302', @R2),
      (5, N'F301', N'F302', @R2)
    ) AS Cases(StepNumber, FileName, Successor, ResolvedStart)
    WHERE StepNumber = @Step;

    -- Seed missing file references. A restored file must not overwrite the reference
    -- already reserved for the normal flow when it becomes the successor again.
    Insert Into #SST (SessionStartTime, EvFileName)
    Select C.SessionStartTime, C.EvFileName
    From
      (
      Select SessionStartTime, EvFileName From #CurrentFileWithUnreadEventsAndNextFile
      UNION ALL
      Select SessionStartTime, EvFileName=NextEvFileName From #CurrentFileWithUnreadEventsAndNextFile
      Where NextEvFileName IS NOT NULL
      ) as c
    Where Not Exists (Select * From #SST as S Where S.EvFileName = C.EvFileName)

    -- Sequence 1 can override an inherited reference. Apply the resolved value only
    -- to the current file, leaving any existing successor reference intact.
    Update S
    Set SessionStartTime = C.SessionStartTime
    From #SST as S
      JOIN #CurrentFileWithUnreadEventsAndNextFile as C
      ON C.EvFileName = S.EvFileName
    Where C.SessionStartTime IS NOT NULL
      And (S.SessionStartTime IS NULL Or S.SessionStartTime <> C.SessionStartTime)

    IF @@ROWCOUNT <> CASE WHEN @Step=4 THEN 1 ELSE 0 END
      THROW 51100, 'Unexpected number of changed references.', 1;
    IF NOT EXISTS (SELECT * FROM #SST WHERE EvFileName=N'F301'
      AND SessionStartTime=CASE WHEN @Step<4 THEN @R1 ELSE @R2 END
      AND DATEPART(TZOFFSET,SessionStartTime)=CASE WHEN @Step<4 THEN -240 ELSE -300 END)
      THROW 51101, 'Wrong reference or offset for F301.', 1;
    IF @Step>=4 AND NOT EXISTS (SELECT * FROM #SST WHERE EvFileName=N'F302' AND SessionStartTime=@R2)
      THROW 51102, 'F302 did not inherit the new reference.', 1;
    SET @Step+=1;
END;
PRINT 'SessionStartTime: OK';
DROP TABLE #SST, #CurrentFileWithUnreadEventsAndNextFile;
