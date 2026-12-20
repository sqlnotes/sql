# z.fn_GetServiceJobName

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetServiceJobName.sql)

## Purpose and behavior

Builds the complete SQL Server Agent job name for a database-owned service job in the current database using the pattern `z_(DatabaseName)_Name` (for example, `z_(MyDB)_Daily processing`).

All Jobs creation, lookup, start/stop, enable/disable, and removal procedures call this function so they resolve the exact same Agent job identity.

## Parameters and defaults

```text
@Name nvarchar(255)
```

- `@Name`: Unprefixed service name.

## Results and side effects

Returns `nvarchar(128)` (scalar). No writes or side effects.

- Quotes the current database name with parentheses via `quotename(db_name(), '(')` and appends `_` and `@Name`.
- Returns `NULL` if `@Name` is `NULL`.

## Transactions, permissions, and limits

- Read-only scalar function with no external dependencies.
- **Intentional truncation**: The return type is `nvarchar(128)` to match SQL Server Agent's 128-character job-name limit. If the database prefix plus `@Name` exceeds 128 UTF-16 code units, SQL Server silently truncates the result. Two distinct `@Name` values that truncate to the same 128 characters refer to the same Agent job.

## Example

```sql
select z.fn_GetServiceJobName(N'Daily processing') FullJobName;
```

## Dependencies

Built-in `db_name()` and `quotename()` functions only.
