# z.usp_SkipTrigger

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SkipTrigger.sql)

## Purpose and behavior

Requests that cooperating triggers skip their work for the current connection by setting or clearing the `SkipTriggerFlag` value in `SESSION_CONTEXT`. Use it around operations that deliberately manage the affected data themselves, then call it without arguments afterward to clear the flag.

You can target triggers by comma-separated parent object names (`@ParentObjectNames`), comma-separated trigger names (`@TriggerNames`), or the literal `'all'`. When neither parameter is `'all'`, the procedure resolves enabled triggers (`is_disabled = 0`) in `sys.triggers` matching either list and stores their comma-separated `object_id` values in `SESSION_CONTEXT(N'SkipTriggerFlag')`. When both parameters are omitted or `null` (or match no enabled triggers), `SkipTriggerFlag` is set to `null`, clearing the skip request.

This procedure does not disable SQL Server triggers in the catalog: only triggers written to consult [z.fn_ShouldSkipTrigger](z.fn_ShouldSkipTrigger.md) with their trigger ID and return early when it returns `1` honor the flag. Other triggers continue running normally.

## Parameters and defaults

```text
@ParentObjectNames nvarchar(max) = null
@TriggerNames nvarchar(max) = null
```

- `@ParentObjectNames`: Comma-separated list of parent table/view names (resolved with `object_id(...)`), or `N'all'` to skip all cooperating triggers.
- `@TriggerNames`: Comma-separated list of trigger names (parsed with `parsename` into schema and trigger name), or `N'all'` to skip all cooperating triggers.

## Results and side effects

No result set. Sets `SESSION_CONTEXT` key `N'SkipTriggerFlag'` on the current connection to `N'all'`, a comma-separated list of matching enabled trigger `object_id` values (up to `nvarchar(4000)`), or `null` to clear the flag.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on` and opens no transaction. Note that `SESSION_CONTEXT` changes are session-scoped and are not rolled back if a transaction rolls back; clear the flag in a `CATCH` block or after the operation completes.
- **Not a security boundary**: This convention relies on trigger cooperation and does not grant permissions or enforce access control.
- **Metadata visibility**: Only triggers visible to the caller in `sys.triggers` can be resolved by name.
- **Permissions**: Requires `EXECUTE` on `z.usp_SkipTrigger`, `sys.sp_set_session_context`, and metadata visibility on the referenced tables and triggers.

## Example

```sql
begin try
	-- Skip cooperating triggers on dbo.Orders for the current connection
	exec z.usp_SkipTrigger @ParentObjectNames = N'dbo.Orders';

	update dbo.Orders set Status = 'Archived' where OrderDate < '2024-01-01';

	-- Clear the skip flag
	exec z.usp_SkipTrigger;
end try
begin catch
	exec z.usp_SkipTrigger;
	throw;
end catch;
```

## Dependencies

`sys.triggers`, `sys.sp_set_session_context`, `string_split`, `string_agg`. Paired with [z.fn_ShouldSkipTrigger](z.fn_ShouldSkipTrigger.md).
