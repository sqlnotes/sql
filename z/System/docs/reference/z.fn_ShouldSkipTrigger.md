# z.fn_ShouldSkipTrigger

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_ShouldSkipTrigger.sql)

## Purpose and behavior

Lets a cooperating trigger check whether the current session requested that it skip execution via [z.usp_SkipTrigger](z.usp_SkipTrigger.md).

The function inspects `session_context(N'SkipTriggerFlag')`. It returns `1` when the flag is set to `N'all'` or when the comma-separated list of trigger object IDs contains `@TriggerID`.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@TriggerID` | `int` | Required | Object ID of the trigger checking whether to skip (typically `@@procid`). |

## Results and side effects

Returns `bit`: `1` if the trigger should skip its work for the current session; otherwise `0`.

- No catalog reads, table writes, or side effects.

## Transactions, permissions, and limits

- Only triggers explicitly written to call `z.fn_ShouldSkipTrigger(@@procid)` and return early honor the skip flag.
- No trigger is disabled in SQL Server's catalog; other sessions are unaffected.
- This convention does not grant permissions or enforce a security boundary.

## Example

```sql
-- Inside a cooperating DML trigger:
if z.fn_ShouldSkipTrigger(@@procid) = 1
	return;
```

## Dependencies

None. Uses built-in `session_context` and `string_split`. Paired with [z.usp_SkipTrigger](z.usp_SkipTrigger.md).
