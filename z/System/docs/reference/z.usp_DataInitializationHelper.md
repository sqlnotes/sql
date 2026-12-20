# z.usp_DataInitializationHelper

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_DataInitializationHelper.sql)

## Purpose and behavior

Generates and prints a reusable `MERGE` initialization script from a table's current rows. Use it to prepare reference-data scripts for deployment, then review and save the printed SQL (for example, inside a `usp_DataInitialization_<Name>` procedure).

The procedure reads the table's rows through [z.usp_GetQueryResultToSQL](z.usp_GetQueryResultToSQL.md), inspects column and key metadata from [z.v_Objects](z.v_Objects.md), and prints the resulting `MERGE` statement via [z.usp_PrintString](z.usp_PrintString.md):

- Computed and `rowversion`/`timestamp` columns are always excluded.
- `@PrimaryKeys` overrides the table's primary key columns when matching `MERGE` rows.
- `@ExcludedColumns` omits additional non-key columns from the generated script (key columns cannot be excluded).
- When `@ForceIdentityColumnInsert = 1` (default) and the table has an included identity column, the generated script wraps the `MERGE` in `set identity_insert <Table> on;` / `off;`. When `0`, identity columns are excluded from the script.
- When `@ForceMatchedDataUpdate = 1` (default) and at least one non-key column remains, the script includes a `WHEN MATCHED` clause that updates rows where any non-key column differs (handling `NULL` inequality).
- A header comment in the printed script records the exact `z.usp_DataInitializationHelper` call used to generate it.

## Parameters and defaults

```text
@FullObjectName sysname
@ForceIdentityColumnInsert bit = 1
@ForceMatchedDataUpdate bit = 1
@PrimaryKeys varchar(max) = null
@ExcludedColumns varchar(max) = null
```

- `@FullObjectName`: Target table name in the current database (resolved via `object_id`).
- `@ForceIdentityColumnInsert`: When `1` (default), includes identity columns and emits `SET IDENTITY_INSERT` statements; when `0`, omits identity columns.
- `@ForceMatchedDataUpdate`: When `1` (default), generates a `WHEN MATCHED` update branch for non-key columns; when `0`, generates insert-only `MERGE` logic.
- `@PrimaryKeys`: Optional comma-separated list of column names to use as the `MERGE` join keys instead of the table's primary key.
- `@ExcludedColumns`: Optional comma-separated list of non-key column names to omit from the `MERGE`.

## Results and side effects

No result set and no table modifications. Prints the generated SQL script to the message stream via [z.usp_PrintString](z.usp_PrintString.md).

- If `@FullObjectName` does not resolve to an object in the current database, returns silently with no output.
- If no key columns remain after applying `@PrimaryKeys` and exclusions, throws error `50000` (`No primary key found`).

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on` and opens no explicit transaction.
- **Sensitive data**: Because the helper prints the table's current rows as literal SQL values without executing the script, review the output before saving or sharing it if the source table contains sensitive data.
- **Date/time precision**: Row values are serialized through [z.usp_GetQueryResultToSQL](z.usp_GetQueryResultToSQL.md), which formats date/time values to second precision (truncating fractional seconds).
- **Permissions**: Requires `SELECT` on the target table, metadata visibility in [z.v_Objects](z.v_Objects.md), and `EXECUTE` on [z.usp_GetQueryResultToSQL](z.usp_GetQueryResultToSQL.md), [z.fn_SplitString](z.fn_SplitString.md), and [z.usp_PrintString](z.usp_PrintString.md).

## Example

```sql
exec z.usp_DataInitializationHelper
	@FullObjectName = N'dbo.StatusLookup',
	@ForceIdentityColumnInsert = 1,
	@ForceMatchedDataUpdate = 1,
	@ExcludedColumns = 'ModifiedDate';
```

## Dependencies

[z.v_Objects](z.v_Objects.md), [z.usp_GetQueryResultToSQL](z.usp_GetQueryResultToSQL.md), [z.fn_SplitString](z.fn_SplitString.md), [z.usp_PrintString](z.usp_PrintString.md).
