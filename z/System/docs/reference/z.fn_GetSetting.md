# z.fn_GetSetting

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetSetting.sql)

## Purpose and behavior

Reads a single database-local text setting from [z.Settings](z.Settings.md) by name. Use it alongside [z.usp_SetSetting](z.usp_SetSetting.md) to share named configuration values (for example, `System.DefaultRetentionDays`) among procedures in the current database.

Values are stored and returned as `nvarchar(max)` text; callers are responsible for type conversion, validation, and any fallback default. Missing settings (`NULL`) and explicitly stored empty strings (`N''`) are distinct.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Name` | `nvarchar(200)` | Required | Setting name to look up in [z.Settings](z.Settings.md) using the database collation. |

## Results and side effects

Returns `nvarchar(max)` containing the stored setting value, or `NULL` when `@Name` is `NULL` or does not exist in [z.Settings](z.Settings.md).

- There is no default-value parameter; wrap the call in `isnull(...)` or `coalesce(...)` if a fallback is needed.
- Read-only; never inserts or modifies rows in [z.Settings](z.Settings.md).

## Transactions, permissions, and limits

- Grant `EXECUTE` on `z.fn_GetSetting` to callers that need to read settings; standard same-owner ownership chaining allows reading [z.Settings](z.Settings.md) through the function.
- [z.Settings](z.Settings.md) does not encrypt values and is not intended for secret storage.

## Example

```sql
select isnull(try_cast(z.fn_GetSetting(N'System.DefaultRetentionDays') as int), 30) as RetentionDays;
```

## Dependencies

- [z.Settings](z.Settings.md)
- Related writer: [z.usp_SetSetting](z.usp_SetSetting.md)
