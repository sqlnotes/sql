-- Triggers
exec z.usp_DropObject @ObjectName = N'z.TRI_v_DatabaseBackupStatus';

-- Procedures
exec z.usp_DropObject @ObjectName = N'z.usp_BackupDatabaseWork';
exec z.usp_DropObject @ObjectName = N'z.usp_BackupDatabasesParallel';
exec z.usp_DropObject @ObjectName = N'z.usp_CleanupBackupRestoreObjects';
exec z.usp_DropObject @ObjectName = N'z.usp_DatabaseBackup';
exec z.usp_DropObject @ObjectName = N'z.usp_RestoreDatabaseExecute';
exec z.usp_DropObject @ObjectName = N'z.usp_RestoreDatabaseTarget';

-- Views
exec z.usp_DropObject @ObjectName = N'z.v_DatabaseBackupStatus';
