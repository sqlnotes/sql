# z.fn_GetFullErrorMessage

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetFullErrorMessage.sql)

## Purpose and behavior

Formats the active SQL Server `CATCH` error context as a readable message string containing error number, severity level, state, procedure name, line number, and error text. Call it inside a `CATCH` block; the caller decides whether to print, log, or raise the returned string. For structured JSON output, use [z.fn_GetFullErrorJson](z.fn_GetFullErrorJson.md).

## Parameters and defaults

This function takes no parameters.

## Results and side effects

Returns `nvarchar(max)` formatted like SQL Server's standard error header followed by the message on a new line:

```text
Msg <ErrorNumber>, Level <ErrorSeverity>, State <ErrorState>, Procedure <ErrorProcedure>, Line <ErrorLine>
<ErrorMessage>
```

- Outside a `CATCH` block (`error_number() is null`), returns `NULL`.
- No catalog reads or side effects.

## Example

```sql
begin try
	select 1 / 0;
end try
begin catch
	print z.fn_GetFullErrorMessage();
end catch;
```

## Dependencies

None. Uses built-in `CATCH` error functions (`error_number`, `error_severity`, `error_state`, `error_procedure`, `error_line`, `error_message`).
