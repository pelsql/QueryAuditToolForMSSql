$parametres = @{
     SourceServer                           = '.\SQL2k19'
     ConsumerServer                         = '.\SQL2K25'
     AuditDirectory                         = 'D:\Audit'
     EmailForAlert                          = 'mauricesql.sql2k25.fullqryaudit@fullqryaudit.com'
     mailServer_name                        = '127.0.0.1'
     RetentionPeriodDays                    = 120
     MaxSpaceInGB_ForExEventSessTargetFiles   = 70
     PrepareOnly                            = $true
     Verbose                                = $true
}