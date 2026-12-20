# z.usp_MoveTablePrepare

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveTablePrepare.sql)

## Purpose and behavior

Prepares an online Change Tracking table rebuild or relocation by creating the replacement shadow table upfront with all indexes, enabling table-level Change Tracking on the source table, deploying the temporary Sync interface view and trigger, and registering the campaign in [`020-Sync`](../../../020-Sync/docs/readme.md) metadata.

Execution flow:

1. Validates `@SourceTransactionIsolationLevel` (rejecting `'read uncommitted'`), `@BatchSize`, `@InitDeltaIntervalInSecond`, `@TableName`, `@PublicationName`, `@Replacement`, `@DatabaseName`, and the presence of the `ChangeTracking` `z.SyncFilter`.
2. Validates that `@TableName` resolves to an existing user table with a non-timestamp primary key, no encrypted/CLR DML triggers, no column named `__$IsDeleted`, and no concurrent active `'Prepared'` swap on the same source table in the same database.
3. Calls [z.usp_MoveEnsurePublication](z.usp_MoveEnsurePublication.md) to resolve or register the same-instance `z.SyncConnection` and resolve, validate, reactivate (when idle), or create the `z.SyncPublication`.
4. Creates `@Replacement` in the same schema with all indexes via [`z.usp_CopyTableSchema`](../../../docs/reference/z.usp_CopyTableSchema.md) (applying `@FileGroupOrPartitionScheme` and `@DataCompression` overrides when supplied).
5. Enables table-level Change Tracking on `@TableName` if not already enabled (database-level Change Tracking must already be enabled).
6. Generates and deploys only the temporary `v_<Replacement>_z_Interface` view and `INSTEAD OF INSERT` trigger via `z.usp_SyncGenerateScripts`.
7. Inserts the `ChangeTracking` `z.SyncConfig` row (`Param1` = quoted source table, `Param2` = quoted replacement table, `TargetObject` = quoted interface view) and seeds `z.SyncProgress` with `Param5 = N'Prepared'`.

## Parameters and defaults

```text
@PublicationName nvarchar(128) = null
@PublicationID int = null output
@TableName nvarchar(max)
@Replacement nvarchar(max) = null output
@FileGroupOrPartitionScheme nvarchar(128) = null
@DataCompression varchar(20) = null
@BatchSize int = 1500
@InitDeltaIntervalInSecond int = 0
@SourceTransactionIsolationLevel varchar(32) = 'read committed'
@DatabaseName nvarchar(max) = null
@ConfigID int = null output
```

- `@PublicationName`: Optional campaign name for `z.SyncPublication`. When both `@PublicationName` and `@PublicationID` are `null`, a unique publication name is generated and its ID is returned via `@PublicationID`. Reuses an existing active swap publication targeting the same database connection, or reactivates an idle inactive swap publication with no active configs (requiring the same database connection when historical configs exist; non-swap Sync publications cannot be reused).
- `@PublicationID`: Optional `OUTPUT`. Existing or newly created `z.SyncPublication.PublicationID`.
- `@TableName`: Required. Existing source user table (one- or two-part name) in the target database; must have a non-timestamp primary key and no encrypted/CLR DML triggers.
- `@Replacement`: Optional `OUTPUT`. One- or two-part replacement shadow table name in the same schema (up to 110 characters for the table identifier so generated trigger names fit 128 characters). When `null`, auto-names `<SourceTable>_Swap_<yyyyMMddHHmmss>_<ffffff>` and returns the quoted `[schema].[table]` name.
- `@FileGroupOrPartitionScheme`: Optional. Passed to `z.usp_CopyTableSchema` to override target filegroup or `PartitionScheme(Column)`.
- `@DataCompression`: Optional. Passed to `z.usp_CopyTableSchema` (`NONE`, `ROW`, `PAGE`, `COLUMNSTORE`, `COLUMNSTORE_ARCHIVE`).
- `@BatchSize`: Sync batch size (`1500` default; `> 0` for API cursor pagination; `0` for direct unpaginated copy).
- `@InitDeltaIntervalInSecond`: Optional interleaved delta interval in seconds during initial load (`0` default disables interleaving).
- `@SourceTransactionIsolationLevel`: Isolation level applied during `z.usp_MoveTableSync` (`'read committed'` default; `'repeatable read'`, `'snapshot'`, or `'serializable'` supported; `'read uncommitted'` rejected).
- `@DatabaseName`: Target database on the same SQL Server instance (`null` defaults to current database; bracketed-first resolution matching `z.usp_SwapTable`).
- `@ConfigID`: Optional `OUTPUT`. Newly created `z.SyncConfig.ConfigID`.

## Results and side effects

- Returns no result set. Populates `@PublicationID`, `@Replacement`, and `@ConfigID`.
- Creates `@Replacement`, its temporary `v_<Replacement>_z_Interface` view and trigger, enables table-level Change Tracking if not already enabled, and writes `z.SyncConnection`, `z.SyncPublication`, `z.SyncConfig`, and `z.SyncProgress` (`Param5 = N'Prepared'`).
- Does not copy table permissions or explicit ownership during preparation (deferred to [z.usp_MoveTableCutover](z.usp_MoveTableCutover.md) right before swapping).
- Throws error `50000` on validation failures, missing `ChangeTracking` filter, duplicate active `'Prepared'` swap on the same table, or non-swap publication reuse; lets SQL Server raise its native error if database-level Change Tracking is disabled.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Has no internal transaction control and does not require a caller transaction (and has no `@ShowPlan` parameter). Callers may wrap it in an outer transaction for all-or-nothing rollback or execute it outside a transaction so `ALTER TABLE ... ENABLE CHANGE_TRACKING` only holds a brief `Sch-M` lock on that table (running outside a transaction may leave partial objects such as a shadow table or publication if a later step fails).
- **Change Tracking prerequisite**: Database-level Change Tracking must already be enabled on `@DatabaseName`. [z.usp_MoveTableCleanup](z.usp_MoveTableCleanup.md) never disables Change Tracking afterward; disable it manually if no longer needed.
- **Reserved column**: Source tables must not contain a column named `__$IsDeleted`.
- **Secondary unique-key conflicts**: The generated `TRI_v_<Replacement>_z_Interface` trigger leaves non-PK unique-key conflict pre-delete statements commented out by default (matching `020-Sync`). If live traffic transfers secondary unique-key values between primary keys during an active swap, review and uncomment that block after `z.usp_MoveTablePrepare` and before running `z.usp_MoveTableSync` (filtered unique indexes are not included in that block).
- **Permissions**: Requires `EXECUTE` on the Sync and schema-copy procedures listed in Dependencies, `ALTER` on the source table and target schema, `CREATE TABLE` / `CREATE VIEW`, and write access to `020-Sync` metadata tables.

## Example

```sql
declare @PubID int, @ConfigID int, @Replacement nvarchar(max);

exec z.usp_MoveTablePrepare
	@PublicationName = N'RebuildOrders',
	@PublicationID = @PubID output,
	@TableName = N'dbo.Orders',
	@Replacement = @Replacement output,
	@FileGroupOrPartitionScheme = N'FG_Swap',
	@DataCompression = 'PAGE',
	@DatabaseName = N'AppDB',
	@ConfigID = @ConfigID output;
```

## Dependencies

`z.fn_ResolveDatabaseName`, `z.fn_SyncGetConfigName`, `z.SeqSyncConfig`, `z.SyncConfig`, `z.SyncFilter`, `z.SyncProgress`, `z.SyncPublication`, `z.usp_CopyTableSchema`, `z.usp_MoveEnsurePublication`, `z.usp_SyncGenerateScripts`, `z.usp_SyncGetTableSchema`, `z.usp_UpdateSyncProgress`.
