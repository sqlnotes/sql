# z.usp_CopyForeignKey

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyForeignKey.sql)

## Purpose and behavior

Scripts or copies table `FOREIGN KEY` constraints from a source database to a target database on the same SQL Server instance using idempotent existence checks. Preserves multi-column key ordering, `ON DELETE` and `ON UPDATE` referential actions, trusted vs. untrusted states, disabled states, and `NOT FOR REPLICATION`.

For each matching foreign key between user tables (`is_ms_shipped = 0`, excluding `sys` and `INFORMATION_SCHEMA` on both parent and referenced tables):

1. Emits an `ALTER TABLE ... ADD CONSTRAINT ... FOREIGN KEY (...) REFERENCES ...` statement (`PartName = 'Foreign Key'`) guarded by parent table existence (`U`), referenced table existence (`U`), and foreign-key absence (`F`). Uses `WITH CHECK` only when `@WithCheck = 1` and the source foreign key is both trusted (`is_not_trusted = 0`) and enabled (`is_disabled = 0`); otherwise uses `WITH NOCHECK`.
2. For each disabled source foreign key (`is_disabled = 1`), emits a follow-up `ALTER TABLE ... NOCHECK CONSTRAINT ...` statement (`PartName = 'Disable Foreign Key'`).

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
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@SchemaName`, `@TableName`: Optional exact-name filters applied to the parent (referencing) table (trimmed; bracketed identifiers are unquoted automatically).
- `@WithCheck`: When `1` (default), trusted and enabled source foreign keys are added `WITH CHECK`. When `0`, all foreign keys are added `WITH NOCHECK`.
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes foreign keys where either the parent or referenced table is in schema `z` if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include schema `z` or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Adds missing `FOREIGN KEY` constraints (and disables those disabled on source) in `@TargetDatabaseName`. Prints warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)`, `Definition nvarchar(max)`, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, or identical source and target databases.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each statement commits independently unless called inside an outer transaction.

Requires metadata visibility on `@SourceDatabaseName` and `ALTER` / `REFERENCES` permissions on the involved tables in `@TargetDatabaseName`. Both parent and referenced tables (and required unique/primary keys on referenced columns) must already exist in `@TargetDatabaseName`.

## Example

```sql
exec z.usp_CopyForeignKey
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@WithCheck = 1,
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
