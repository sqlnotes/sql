# z.fn_GetFullErrorJson

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetFullErrorJson.sql)

## Purpose and behavior

Formats the active SQL Server `CATCH` error context as a single JSON object for structured logging. Call it inside a `CATCH` block. For human-readable plain text instead of JSON, use [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).

## Parameters and defaults

This function takes no parameters.

## Results and side effects

Returns `nvarchar(max)` containing a JSON object with `ErrorNumber`, `ErrorSeverity`, `ErrorState`, `ErrorProcedure`, `ErrorLine`, and `ErrorMessage` (generated with `for json path, include_null_values, without_array_wrapper`).

- Fields with `NULL` values (such as `ErrorProcedure` for ad-hoc batches) are explicitly included as JSON `null`.
- Outside a `CATCH` block (`error_number() is null`), returns SQL `NULL`.
- No catalog reads or side effects.

## Example

```sql
begin try
	select 1 / 0;
end try
begin catch
	select z.fn_GetFullErrorJson() as ErrorJson;
end catch;
```

## Dependencies

None. Uses built-in `CATCH` error functions (`error_number`, `error_severity`, `error_state`, `error_procedure`, `error_line`, `error_message`) and `for json path`.
