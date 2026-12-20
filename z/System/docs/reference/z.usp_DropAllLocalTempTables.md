# z.usp_DropAllLocalTempTables

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_DropAllLocalTempTables.sql)

## Purpose and behavior

Removes local temporary tables (`#...`) visible to the call in the current session. Use it when deliberately cleaning up a session's temporary work tables in an interactive or batch workflow.

The procedure switches to `tempdb` in a dynamic SQL batch, queries `tempdb.sys.tables` for tables whose names start with `#` (excluding global temporary tables `##...`) and resolve with `object_id(...)` in the cleanup execution context, and executes `DROP TABLE` for each matched table.

## Parameters and defaults

None.

## Results and side effects

No result set. Drops all matching local temporary tables resolved in `tempdb` for the current execution context. Global temporary tables (`##...`) are excluded.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on` and opens no transaction.
- **Scope caveat**: Selection depends on `tempdb` metadata visibility and which names resolve in the dynamic execution context, so review that scope before calling it in a shared or nested-procedure workflow.
- **Permissions**: Requires permission to view `tempdb.sys.tables` and `DROP` the selected local temporary tables.

## Example

```sql
exec z.usp_DropAllLocalTempTables;
```

## Dependencies

`tempdb.sys.tables`.
