# z.usp_SyncCopy

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncCopy.sql)

## Purpose and behavior

Copies rows returned by `@SourceScript` into a local target object (`@TargetObject`, typically a target table or its `v_<Table>_z_Interface` view) while invoking configured lifecycle event scripts from `z.SyncConfigEvent` and reporting batch progress through `z.usp_UpdateSyncProgress`. `z.usp_SyncOne` calls this procedure after filter evaluation and optional target deployment.

Execution order:

1. Runs `PreExecution` hooks in order: `Controller`, `Source`, `Target`.
2. Describes the first result set of `@SourceScript` on the source database via `sys.dm_exec_describe_first_result_set` to build the explicit target column list.
3. Publishes `@IsInitializationCompleted` in `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')` and transfers rows:
   - When `@BatchSize > 0` (default `1500`): opens a read-only fast-forward API cursor (`sys.sp_cursoropen`) on the source database and loops `sys.sp_cursorfetch` into `INSERT INTO @TargetObject (...) EXEC ...`.
   - When `@BatchSize <= 0` or `null`: executes `@SourceScript` in a single `INSERT INTO @TargetObject (...) EXEC ...`.
   - Before each batch, runs `PreBatch` hooks (`Controller`, `Source`, `Target`) and refreshes `z.Sync.IsInitializationCompleted` in session context if any `PreBatch` hook ran.
   - After each non-empty batch (`@@rowcount > 0`), runs `PostBatch` hooks (`Target`, `Source`, `Controller`) and calls `z.usp_UpdateSyncProgress` with cumulative `@BatchCount` and `@TotalRows`.
4. Restores the prior `z.Sync.IsInitializationCompleted` session context value (even on error).
5. Runs `PostExecution` hooks in order: `Target`, `Source`, `Controller`. If no `Controller`/`PostExecution` hook exists and `@IsInitializationCompleted` is `0`, sets `@IsInitializationCompleted = 1`.

All hook scripts and `@SourceScript` receive `@ConfigID`, `@PublicationID`, `@IsInitializationCompleted output`, `@Param1`–`@Param6 output`, and `@Param1Bigint`–`@Param6Bigint` (derived via `z.fn_SqlVariantToBigint` after each step).

## Parameters and defaults

```text
@ConfigID int
@PublicationID int
@SourceScript nvarchar(max)
@TargetObject nvarchar(256)
@BatchSize int = 1500
@Param1 sql_variant = null output
@Param2 sql_variant = null output
@Param3 sql_variant = null output
@Param4 sql_variant = null output
@Param5 sql_variant = null output
@Param6 sql_variant = null output
@SourceDatabaseName sysname = null
@TargetDatabaseName sysname = null
@IsInitializationCompleted bit = 1 output
@FilteredScript nvarchar(max) = null
@InitDeltaIntervalInSecond int = 0
@BatchCount int = 0 output
@TotalRows bigint = 0 output
@RunExecutionEvents bit = 1
```

- `@TargetObject`: 1-, 2-, or 3-part target object name. Four-part names or blank strings throw error `50000`.
- `@SourceDatabaseName` / `@TargetDatabaseName`: Target databases on the local SQL Server instance. When `null`, `@SourceDatabaseName` defaults to the current database; `@TargetDatabaseName` falls back to the database part of `@TargetObject`, then the current database.
- `@BatchSize`: Rows per cursor fetch (`1500` by default). Values `<= 0` or `null` disable cursor batching and execute a single insert.
- `@Param1`–`@Param6` and `@IsInitializationCompleted`: In/out parameters passed through hooks and source scripts (`@IsInitializationCompleted` coalesces `null` to `1`).
- `@FilteredScript`, `@InitDeltaIntervalInSecond`: Optional interleaved-delta settings supplied by `z.usp_SyncOne` during initialization (`@IsInitializationCompleted = 0`). When `@InitDeltaIntervalInSecond > 0` in cursor mode, pauses between batches while the cursor remains open whenever the interval elapses to evaluate the filter with `@EvaluateAsDelta = 1`, copy `@FilteredScript` via a nested `z.usp_SyncCopy` (`@RunExecutionEvents = 0`), checkpoint `Param3`–`Param6` (`@SaveParameters = 1`), and propagate delta outputs (including explicit `NULL`s) back to the outer state. See [Architecture and limitations](../architecture.md#copy-pipeline-and-lifecycle-hooks-zuspsynccopy).
- `@BatchCount` / `@TotalRows`: In/out cumulative batch and row counters shared across interleaved deltas and initialization batches.
- `@RunExecutionEvents`: When `1` (default), runs `PreExecution` and `PostExecution` hooks (and auto-completes `@IsInitializationCompleted = 1` when no `Controller`/`PostExecution` hook exists). Set to `0` on nested interleaved delta calls so outer `PreExecution`/`PostExecution` hooks run only once.

## Results and side effects

No result set. Updates `@Param1`–`@Param6` and `@IsInitializationCompleted` output parameters, inserts rows into `@TargetObject`, executes configured `z.SyncConfigEvent` scripts, and updates `BatchCount` and `TotalRows` in `z.SyncProgress` after each non-empty batch.

Throws error `50000` when:
- `@TargetObject` is empty, unparseable, or 4-part.
- `sys.dm_exec_describe_first_result_set` returns an error, no non-hidden columns, an unnamed column, or case-insensitive duplicate column names.
- `sys.sp_cursoropen` fails to return a positive cursor handle.

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no transaction of its own; each batch insert and hook commits independently unless called inside an outer transaction. If an error occurs while an API cursor is open, the `CATCH` block closes the cursor and restores `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')` before rethrowing.

Source and target must be on the local SQL Server instance. `@SourceScript` must be describable by `sys.dm_exec_describe_first_result_set` (scripts whose output metadata cannot be determined statically will fail).

Requires `SELECT` on `z.SyncConfigEvent`, `EXECUTE` on `z.fn_SqlVariantToBigint`, `z.usp_UpdateSyncProgress`, `sys.sp_executesql`, `sys.sp_cursoropen`/`sp_cursorfetch`/`sp_cursorclose`, and `sys.sp_set_session_context`, plus permissions to run `@SourceScript` and hook scripts and `INSERT` into `@TargetObject`.

## Example

```sql
declare @IsInit bit = 0;

exec z.usp_SyncCopy
	@ConfigID = 10,
	@PublicationID = 1,
	@SourceScript = N'select OrderID, Amount, cast(0 as bit) as __$IsDeleted from dbo.Orders;',
	@TargetObject = N'dbo.v_Orders_z_Interface',
	@BatchSize = 1500,
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@IsInitializationCompleted = @IsInit output;
```

## Dependencies

`z.SyncConfigEvent`, `z.fn_SqlVariantToBigint`, `z.usp_SyncEvaluateFilter`, `z.usp_UpdateSyncProgress`.
