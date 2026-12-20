# z.usp_CopyCheckConstraint

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyCheckConstraint.sql)

## Purpose and behavior

Scripts or copies table `CHECK` constraints from a source database to a target database on the same SQL Server instance using idempotent existence checks. Preserves constraint definitions, trusted vs. untrusted states, disabled states, and `NOT FOR REPLICATION`.

For each matching user table constraint (`is_ms_shipped = 0`, excluding `sys` and `INFORMATION_SCHEMA`):

1. Emits an `ALTER TABLE ... ADD CONSTRAINT ... CHECK ...` statement (`PartName = 'Check Constraint'`) guarded by target table existence (`U`) and target constraint absence (`C`). Uses `WITH CHECK` only when `@WithCheck = 1` and the source constraint is both trusted (`is_not_trusted = 0`) and enabled (`is_disabled = 0`); otherwise uses `WITH NOCHECK`.
2. For each disabled source constraint (`is_disabled = 1`), emits a follow-up `ALTER TABLE ... NOCHECK CONSTRAINT ...` statement (`PartName = 'Disable Check Constraint'`).

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@SchemaName nvarchar(258) = null
@TableName nvarchar(258) = null
@WithCheck bit = 1
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`) for standalone scripting.
- `@SchemaName`, `@TableName`: Optional exact-name filters (trimmed; bracketed identifiers such as `[dbo]` are unquoted automatically).
- `@WithCheck`: When `1` (default), trusted and enabled source constraints are added `WITH CHECK`. When `0`, all constraints are added `WITH NOCHECK`.
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes schema `z` if Schema Z is installed in `@SourceDatabaseName` (`z.Systems` exists or source is the current database). Pass `0` to include schema `z` or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless the session has an uncommittable transaction (`xact_state() = -1`). When `0`, rethrows on the first error.
- `@ShowPlan`, `@PlanJson`: `@ShowPlan = 0` executes against `@TargetDatabaseName`; `1` returns `(Ordinal, PartName, Definition)` and populates `@PlanJson` (JSON array, `'[]'` when empty) without making changes; `2` populates `@PlanJson` with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Adds missing `CHECK` constraints (and disables those that are disabled on source) in `@TargetDatabaseName`. Prints warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)`, `Definition nvarchar(max)` ordered by `Ordinal`, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, or identical source and target databases.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each statement commits independently unless called inside an outer transaction. If an outer transaction becomes uncommittable (`xact_state() = -1`), errors are rethrown even when `@ContinueOnError = 1`.

Requires metadata visibility on `@SourceDatabaseName` and `ALTER` permission on target tables in `@TargetDatabaseName`. Target tables must already exist (constraints whose target table is missing are skipped by the existence guard).

## Example

```sql
-- Preview CHECK constraints to copy for schema dbo
exec z.usp_CopyCheckConstraint
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@SchemaName = N'dbo',
	@ShowPlan = 1;

-- Execute copy
exec z.usp_CopyCheckConstraint
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@SchemaName = N'dbo';
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
