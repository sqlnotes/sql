# z.usp_SuppressBackupSuccessMessages

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SuppressBackupSuccessMessages.sql)

## Purpose and behavior

Reduces routine backup noise in the SQL Server error log and Windows application event log for the entire SQL Server instance by enabling global trace flag `3226`. Failed backups remain logged, and client command output is unchanged.

The procedure checks `DBCC TRACESTATUS (3226, -1) WITH NO_INFOMSGS` first and executes `DBCC TRACEON (3226, -1) WITH NO_INFOMSGS` only when global trace flag `3226` is not already active. If the flag is already enabled, the procedure succeeds without calling `DBCC TRACEON`.

Installation defines this procedure without calling it automatically. Use it only when your backup monitoring does not rely on successful backup entries in the SQL Server error log. See Microsoft's [trace flag documentation](https://learn.microsoft.com/en-us/sql/t-sql/database-console-commands/dbcc-traceon-trace-flags-transact-sql).

## Parameters and defaults

None.

## Results and side effects

No result set. Enables global trace flag `3226` instance-wide when not already enabled.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount, xact_abort on` and opens no transaction.
- **Instance lifetime**: The runtime setting applies to the entire SQL Server instance and is lost when SQL Server restarts unless `-T3226` is separately configured as a SQL Server startup parameter. This procedure does not modify startup configuration.
- **`INSERT ... EXEC` restriction**: Internally executes `INSERT INTO @TraceStatus ... EXEC (N'dbcc tracestatus (3226, -1) with no_infomsgs;')`, so it cannot be called inside another `INSERT ... EXEC` statement.
- **Permissions**: Enabling a global trace flag with `DBCC TRACEON` requires membership in the `sysadmin` fixed server role. Permission and `DBCC` errors propagate directly to the caller.

## Example

```sql
exec z.usp_SuppressBackupSuccessMessages;
```

## Dependencies

`DBCC TRACESTATUS`, `DBCC TRACEON`.
