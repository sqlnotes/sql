# z.usp_SetLargeValueOutOfRow

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SetLargeValueOutOfRow.sql)

## Purpose and behavior

Enables SQL Server's `large value types out of row` table option (`sys.sp_tableoption`) for a single user table or for every eligible user table in the current database.

A table is eligible when it has at least one `max`-length column (`sys.columns.max_length = -1`, such as `varchar(max)`, `nvarchar(max)`, or `varbinary(max)`) and currently has `large_value_types_out_of_row = 0`.

[z.usp_GeneralHourlyMaintenance_System](z.usp_GeneralHourlyMaintenance_System.md) calls this procedure with no arguments during hourly maintenance so newly created tables with `max` columns automatically receive out-of-row storage.

## Parameters and defaults

```text
@FullTableName nvarchar(517) = null
```

- `@FullTableName`: Optional two-part schema-qualified table name (`schema.table`) in the current database. When omitted or `null`, processes all eligible tables in the current database. If `@FullTableName` is not a two-part name (missing schema, or includes a database/server qualifier) or does not resolve to an eligible user table in the current database, the procedure returns silently without making any change.

## Results and side effects

No result set. Calls `sys.sp_tableoption` with `@OptionName = 'large value types out of row'` and `@OptionValue = 'on'` on each matching eligible table.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on` and opens no explicit transaction.
- **Permissions**: Requires `ALTER` permission on each affected table and metadata visibility on `sys.tables` and `sys.columns`.

## Example

```sql
-- Enable out-of-row large-value storage on one table
exec z.usp_SetLargeValueOutOfRow @FullTableName = N'dbo.Documents';

-- Enable out-of-row large-value storage on all eligible tables in the current database
exec z.usp_SetLargeValueOutOfRow;
```

## Dependencies

`sys.tables`, `sys.columns`, `sys.sp_tableoption`.
