# z.usp_CopyTableIdentity

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyTableIdentity.sql)

## Purpose and behavior

Synchronizes table `IDENTITY` current values from a source database to matching tables in a target database on the same SQL Server instance using overflow-proof `decimal(38, 0)` calculations and clean unguarded `DBCC CHECKIDENT(..., RESEED, ...) WITH NO_INFOMSGS` statements.

Synchronization is **advance-only** when `@TargetDatabaseName` is supplied:

- Matches source tables to target identity tables using the target database's collation.
- Handles both positive and negative increments and distinguishes populated tables (`last_value is not null`) from unpopulated tables (`last_value is null`, using `ident_current()`).
- Leaves target tables untouched when the target identity is already at or ahead of the source.
- Accounts for SQL Server's `DBCC CHECKIDENT` behavior on unpopulated vs. populated tables so the next inserted row in the target receives a value strictly past the source's last issued value.
- If a source table's identity is exhausted (at or within one increment of the target column's type bound) and the target table is unpopulated (`TargetLastValue is null`), prints a warning (or throws error `50000` when `@ContinueOnError = 0` and `@ShowPlan = 0`) instead of overflowing `RESEED`.
- When `@TargetDatabaseName` is omitted in preview mode (`@ShowPlan in (1, 2)`), scripts `DBCC CHECKIDENT` for every source identity table that has a `last_value` or a non-seed `ident_current()`.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@SchemaName nvarchar(258) = null
@TableName nvarchar(258) = null
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@SchemaName`, `@TableName`: Optional exact-name filters (trimmed; bracketed identifiers are unquoted automatically).
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes schema `z` if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include schema `z` or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), prints warnings for exhausted unpopulated targets and catches per-statement execution errors via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, throws on exhausted unpopulated targets (in execution mode) and rethrows on the first execution error.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Runs `DBCC CHECKIDENT(..., RESEED, ...) WITH NO_INFOMSGS` against `@TargetDatabaseName` for each matching table that needs to advance. Prints warnings on exhausted unpopulated targets or caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)` (`'Identity Reseed'`), `Definition nvarchar(max)`, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, identical source and target databases, or an exhausted unpopulated target when `@ContinueOnError = 0` and `@ShowPlan = 0`.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each `DBCC CHECKIDENT` statement commits independently unless called inside an outer transaction.

Requires metadata visibility on `@SourceDatabaseName` and `ALTER` (or table ownership / `db_ddladmin` / `db_owner`) on target tables in `@TargetDatabaseName` to execute `DBCC CHECKIDENT`. Tables that exist in source without a matching identity column in target are skipped.

## Example

```sql
exec z.usp_CopyTableIdentity
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
