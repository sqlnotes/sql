# z.usp_RefeshAllSQLModules

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_RefeshAllSQLModules.sql)

## Purpose and behavior

Refreshes SQL Server's stored metadata for all visible, non-encrypted SQL modules (`sys.sql_modules` where `definition is not null`) in the current database in schema-and-name order. Use it after altering tables or views that dependent modules reference.

The public object name is intentionally spelled `Refesh`. Each pass calls `sys.sp_refreshsqlmodule` on every visible module. When `@RefreshTimes` is greater than `1`, the procedure recurses until the requested number of passes finishes (useful when modules depend on other modules refreshed later in alphabetical order).

## Parameters and defaults

```text
@RefreshTimes int = 1
```

- `@RefreshTimes`: Number of full refresh passes to execute. Defaults to `1`.

## Results and side effects

No result set. Updates SQL Server's stored module metadata for each visible SQL module in the current database.

On the first error, processing stops immediately and throws error `50000`, state `12`, with the failing module name and underlying `error_message()`.

## Transactions, permissions, and limits

- **Transactions**: Opens no explicit transaction. Modules refreshed before a failure remain refreshed.
- **Module signatures**: Calling `sys.sp_refreshsqlmodule` can drop digital signatures associated with a signed module.
- **Recursion limit**: `@RefreshTimes` recurses once per pass, so values exceeding SQL Server's nested-procedure limit (`32` minus current nesting level) will fail.
- **Permissions**: Requires `ALTER` permission on each refreshed module (or higher database DDL permissions) and `VIEW DEFINITION` metadata visibility on `sys.sql_modules`.

## Example

```sql
-- Refresh all visible SQL modules twice to resolve chained view/function dependencies
exec z.usp_RefeshAllSQLModules @RefreshTimes = 2;
```

## Dependencies

`sys.sql_modules`, `sys.sp_refreshsqlmodule`.
