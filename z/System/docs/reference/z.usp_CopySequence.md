# z.usp_CopySequence

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopySequence.sql)

## Purpose and behavior

Scripts or copies user sequence objects (`sys.sequences`, `is_ms_shipped = 0`) from a source database to a target database on the same SQL Server instance using idempotent creation checks and optional current-value synchronization.

For each matching sequence (ordered by schema and sequence name):

1. **Sequence**: Emits an idempotent `CREATE SEQUENCE` statement preserving the data type (including user-defined alias types and `decimal`/`numeric` precision), `START WITH` (clamped into `[minvalue, maxvalue]`), `INCREMENT BY`, `MINVALUE`, `MAXVALUE`, `CYCLE`/`NO CYCLE`, and `CACHE`/`NO CACHE` settings.
2. **Sequence Restart** (when `@SyncCurrentValue = 1`): Emits an `ALTER SEQUENCE ... RESTART WITH ...` statement so the target's next value matches the source's next value. For an exhausted non-cycling sequence (`last_used_value is not null`, `is_cycling = 0`, and `current_value` has no room for another increment), restarts at `current_value` and consumes one value so the target remains in the same exhausted state.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@SchemaName nvarchar(258) = null
@SequenceName nvarchar(258) = null
@SyncCurrentValue bit = 1
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@SchemaName`, `@SequenceName`: Optional exact-name filters (trimmed; bracketed identifiers are unquoted automatically).
- `@SyncCurrentValue`: When `1` (default), resets each matching target sequence to exact parity with the source's current value (re-running with `@SyncCurrentValue = 1` resets target to source's value even if target was ahead). Pass `0` to create missing sequences without altering existing sequence values.
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes schema `z` if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include schema `z` or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Creates missing sequences and (when `@SyncCurrentValue = 1`) restarts sequence values in `@TargetDatabaseName`. Prints warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)` (`'Sequence'`, `'Sequence Restart'`), `Definition nvarchar(max)`, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, or identical source and target databases.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each statement commits independently unless called inside an outer transaction.

Requires metadata visibility on `@SourceDatabaseName` and `CREATE SEQUENCE` / `ALTER` (plus `UPDATE` if replicating an exhausted non-cycling sequence) in `@TargetDatabaseName`. Target schemas and any user-defined alias types used by sequences must already exist in `@TargetDatabaseName`.

## Example

```sql
-- Preview sequence creation and value synchronization
exec z.usp_CopySequence
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@SyncCurrentValue = 1,
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
