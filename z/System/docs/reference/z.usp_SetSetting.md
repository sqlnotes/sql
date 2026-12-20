# z.usp_SetSetting

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SetSetting.sql)

## Purpose and behavior

Creates, updates, or removes a named text setting in [z.Settings](z.Settings.md) in the current database. Supply a text value to create or update the setting, or `null` to remove an existing setting. Use [z.fn_GetSetting](z.fn_GetSetting.md) to read values back.

Behavior rules:

- **Name normalization**: Trims trailing spaces from `@Name` (`rtrim`). If `@Name` is `null` or blank after trimming, the procedure returns without modifying [z.Settings](z.Settings.md).
- **Insert**: When no row exists for `@Name`, inserts `(Name, Value, Description)`. Inserting requires a non-null `@Value` (because `z.Settings.Value` is `not null`). A new row may have a `null` `@Description`.
- **Insert-only mode (`@InsertOnly = 1`)**: When the setting already exists, leaves the row unchanged (neither updated nor deleted).
- **Delete**: When `@InsertOnly = 0` (or `null`), the setting exists, and `@Value` is `null`, deletes the row.
- **Update and no-op**: When `@InsertOnly = 0` (or `null`) and the setting exists with a non-null `@Value`, equal values skip the entire update, including any supplied `@Description`. On a value change, a `null` `@Description` preserves the existing description, while an empty string (`N''`) clears it.

## Parameters and defaults

```text
@Name nvarchar(200)
@Value nvarchar(max)
@Description nvarchar(1000) = null
@InsertOnly bit = 0
```

- `@Name`: Setting name (trailing spaces trimmed; `null` or blank is a no-op). Names use the database collation and commonly use dotted groups such as `System.DefaultRetentionDays`.
- `@Value`: Unicode text value (empty strings are valid and distinct from missing settings), or `null` to delete an existing setting when `@InsertOnly = 0`.
- `@Description`: Optional description. Preserves the existing description when `null` during an update; clears it when `N''`.
- `@InsertOnly`: When `1`, inserts missing settings only and leaves existing settings unchanged. Defaults to `0`.

## Results and side effects

No result set. Inserts, updates, or deletes at most one row in [z.Settings](z.Settings.md).

## Transactions, permissions, and limits

- **Concurrency and transactions**: Sets `nocount, xact_abort on` and uses `merge ... with (holdlock)` to serialize concurrent writes to the same setting name. Within a caller transaction, locks are held until that transaction completes, so normal blocking and deadlocks are still possible. Because `xact_abort` is `on`, runtime errors (such as inserting a new setting with `@Value = null`) can abort the caller's transaction.
- **Storage**: Settings are plain text; consumers own type conversion and validation. [z.Settings](z.Settings.md) does not provide encrypted secret storage.
- **Permissions**: Grant `EXECUTE` on `z.usp_SetSetting` to writers; ordinary same-owner ownership chaining permits access to [z.Settings](z.Settings.md).

## Example

```sql
-- Create or update a setting with a description
exec z.usp_SetSetting
	@Name = N'System.DefaultRetentionDays',
	@Value = N'30',
	@Description = N'Default retention period in days.';

select z.fn_GetSetting(N'System.DefaultRetentionDays');

-- Update the value while keeping the existing description
exec z.usp_SetSetting
	@Name = N'System.DefaultRetentionDays',
	@Value = N'60';

-- Remove the setting
exec z.usp_SetSetting
	@Name = N'System.DefaultRetentionDays',
	@Value = null;
```

## Dependencies

[z.Settings](z.Settings.md). Paired with [z.fn_GetSetting](z.fn_GetSetting.md).
