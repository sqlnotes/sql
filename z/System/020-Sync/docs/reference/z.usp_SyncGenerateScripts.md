# z.usp_SyncGenerateScripts

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncGenerateScripts.sql)

## Purpose and behavior

Inspects a local source table's columns, default constraints, primary key, and enabled indexes, and produces four idempotent target deployment DDL scripts returned via output parameters:

1. `@CreateSchema`: Creates the target schema if it does not exist.
2. `@CreateTable`: Transactional DDL script that creates the target table if missing, adds missing columns or alters drifted non-computed columns, adds computed columns, creates enabled non-hypothetical indexes (primary key, unique constraints, unique/non-unique rowstore, and clustered/nonclustered columnstore indexes with padding, fillfactor, ignore_dup_key, filter, and compression options), and adds missing default constraints.
3. `@CreateInterface`: `CREATE OR ALTER VIEW <TargetSchema>.v_<TargetTable>_z_Interface` returning `TOP 0` typed columns plus `__$IsDeleted`.
4. `@CreateTrigger`: `CREATE OR ALTER TRIGGER <TargetSchema>.TRI_v_<TargetTable>_z_Interface` (`INSTEAD OF INSERT` on the `v_<TargetTable>_z_Interface` view) that merges incoming rows into the target table (inserts, change-filtered updates, and deletes), manages `SET IDENTITY_INSERT ... ON/OFF` when an identity column exists, and includes commented-out templates for checking `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')` and removing conflicting unique-key rows on different primary keys.

`z.usp_SyncGenerateConfig` calls this procedure to populate `z.SyncSubscriptionInitializationScript`, or you can call it directly to preview or customize target DDL before deployment.

## Parameters and defaults

```text
@FullTableName nvarchar(256)
@SourceDatabaseName sysname = null
@TargetTableName nvarchar(256) = null
@CreateSchema nvarchar(max) = null output
@CreateTable nvarchar(max) = null output
@CreateInterface nvarchar(max) = null output
@CreateTrigger nvarchar(max) = null output
@AlternatePrimaryKey varchar(3000) = null
@UseVarcharDateTime bit = 0
```

- `@FullTableName`: Source table name in `@SourceDatabaseName` (or the current database when `null`).
- `@TargetTableName`: Optional 1- or 2-part target name (`[Schema].[Table]` or `[Table]`). Defaults to the source schema and table name. When the target schema or table name differs from the source, default-constraint and index names are regenerated via `z.fn_GetExpectedName` (with numeric suffixes if deduplication is needed).
- `@AlternatePrimaryKey`: Comma-separated list of column names to use as the merge key instead of the physical primary key. When it differs from the physical PK, the generated trigger includes a dedicated delete block that matches on the alternate key and falls back to the physical PK when alternate-key columns are `null` on delete rows.
- `@UseVarcharDateTime`: When `1`, exposes `datetime*` and `time*` columns as `varchar(100)` in `@CreateInterface` and converts them back with `convert(<type>, ..., 121)` in `@CreateTrigger`.

## Results and side effects

No result set and no persistent database changes (uses temporary tables only). Populates `@CreateSchema`, `@CreateTable`, `@CreateInterface`, and `@CreateTrigger` output parameters.

Throws error `50000` when:
- `@FullTableName` is null/blank or cannot be resolved in `@SourceDatabaseName`.
- `@TargetTableName` contains a database/server qualifier, is invalid, or is too long to form `v_<Table>_z_Interface` and `TRI_v_<Table>_z_Interface`.
- `@AlternatePrimaryKey` is empty, references an unknown column, or contains duplicate columns.
- The table has neither a physical primary key nor a valid `@AlternatePrimaryKey`.

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and performs read-only metadata inspection on the local source database (no explicit transaction). The generated `@CreateTable` script itself wraps its DDL steps in a `BEGIN TRANSACTION` / `COMMIT` / `ROLLBACK` block.

Supports only local same-instance source databases. Requires catalog visibility (`VIEW DEFINITION`) on the source table and `EXECUTE` on `z.usp_SyncGetTableSchema` and `z.fn_GetExpectedName`.

Source tables must not already define a column named `__$IsDeleted` (reserved by `@CreateInterface` and `@CreateTrigger`). Generated `MERGE` update predicates compare character, `varbinary`/`image`, and `datetimeoffset` columns using exact value checks (`varbinary`, `datalength`, and `datepart(tzoffset, ...)`) so case-only, trailing-space, trailing-zero binary, and timezone-offset-only updates are applied while genuinely unchanged rows are still skipped.

## Example

```sql
declare	@CreateSchema nvarchar(max), @CreateTable nvarchar(max),
		@CreateInterface nvarchar(max), @CreateTrigger nvarchar(max);

exec z.usp_SyncGenerateScripts
	@FullTableName = N'dbo.Orders',
	@SourceDatabaseName = N'SourceDB',
	@TargetTableName = N'stage.Orders',
	@CreateSchema = @CreateSchema output,
	@CreateTable = @CreateTable output,
	@CreateInterface = @CreateInterface output,
	@CreateTrigger = @CreateTrigger output;

select @CreateSchema as CreateSchema, @CreateTable as CreateTable,
	   @CreateInterface as CreateInterface, @CreateTrigger as CreateTrigger;
```

## Dependencies

`z.usp_SyncGetTableSchema`, `z.fn_GetExpectedName`.
