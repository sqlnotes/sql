-- Procedures
exec z.usp_DropObject @ObjectName = N'z.usp_SwapTablePrepare';
exec z.usp_DropObject @ObjectName = N'z.usp_SwapTableSync';
exec z.usp_DropObject @ObjectName = N'z.usp_SwapTableCutover';
exec z.usp_DropObject @ObjectName = N'z.usp_SwapTableCleanup';
