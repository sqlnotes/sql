# z.usp_WorkerPoolGetNames

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_WorkerPoolGetNames.sql)

## Purpose and behavior

Allocates a new WorkerPool `@ActionID`, derives the `@TaskProcedurePrefix` for generated task procedures, and marks the calling SQL request's `CONTEXT_INFO` with [z.fn_WorkerPoolParentContext](z.fn_WorkerPoolParentContext.md).

Call this procedure first before creating generated task procedures in schema `z`. Marking `CONTEXT_INFO` before task creation ensures concurrent [z.usp_WorkerPoolCleanup](z.usp_WorkerPoolCleanup.md) sweeps recognize the new action as active and do not drop its newly created task procedures.

## Parameters and defaults

```text
@ActionID uniqueidentifier output,
@TaskProcedurePrefix sysname output
```

- `@ActionID`: Output parameter receiving a newly generated `uniqueidentifier` composed from UTC timestamp (`sysutcdatetime()`), `next value for z.SeqGeneralID`, and `@@spid`.
- `@TaskProcedurePrefix`: Output parameter receiving `usp_WorkerPool_<32 lowercase hex digits>_Task_`. Append a unique task suffix (or `<Group>_<suffix>` when running multiple concurrent groups under one action) when creating each parameterless task procedure in schema `z`.

## Results and side effects

No result set.

- Advances `z.SeqGeneralID` by 1.
- Sets the current session's `CONTEXT_INFO` to `z.fn_WorkerPoolParentContext(@ActionID)`.

## Transactions, permissions, and limits

- Sets `nocount, xact_abort on`.
- Do not overwrite `CONTEXT_INFO` between `z.usp_WorkerPoolGetNames` and completion of [z.usp_WorkerPoolStart](z.usp_WorkerPoolStart.md) (or [z.usp_WorkerPoolWait](z.usp_WorkerPoolWait.md) when using `@Wait = 0`).
- Run one WorkerPool action at a time per connection.
- Requires `UPDATE` permission on `z.SeqGeneralID` and `EXECUTE` on `z.fn_WorkerPoolParentContext`.

## Example

```sql
declare	@ActionID uniqueidentifier,
		@TaskPrefix sysname;

exec z.usp_WorkerPoolGetNames
	@ActionID = @ActionID output,
	@TaskProcedurePrefix = @TaskPrefix output;

select @ActionID ActionID, @TaskPrefix TaskProcedurePrefix;
```

## Dependencies

`z.SeqGeneralID`, [z.fn_WorkerPoolParentContext](z.fn_WorkerPoolParentContext.md).
