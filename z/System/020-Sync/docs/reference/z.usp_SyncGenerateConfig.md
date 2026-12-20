# z.usp_SyncGenerateConfig

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncGenerateConfig.sql)

## Purpose and behavior

Generates and registers a complete sync configuration in `z.SyncConfig` from a local source table. It inspects the source table's schema, builds the initialization and incremental `SELECT` scripts for the requested `@SyncMethod`, optionally generates and stores target DDL scripts in `z.SyncSubscriptionInitializationScript` via `z.usp_SyncGenerateScripts`, enables Change Tracking or Change Data Capture on the source table when required, and inserts or updates the config.

Supported `@SyncMethod` values:

- `RowVersion` (default): Requires a `rowversion`/`timestamp` column that is the leading key of an enabled, unfiltered rowstore index; generates an incremental query using `with (forceseek, index(...))` over `@Param3`–`@Param4`.
- `ChangeTracking`: Enables Change Tracking via `z.usp_SyncEnableChangeTracking` and generates an incremental query using `changetable(changes ..., @Param3Bigint)`.
- `ChangeDataCapture`: Enables CDC via `z.usp_SyncEnableChangeDataCapture` and generates an incremental query using `cdc.fn_cdc_get_net_changes_<instance>`.
- `Snapshot`: Uses the full-table `SELECT` for both initialization and filtered scripts.

`timestamp`/`rowversion` columns and non-key computed columns are excluded from the generated `SELECT` projection, and `__$IsDeleted` is appended. The config name is computed with `z.fn_SyncGetConfigName(@PublicationID, @TargetQuotedTableName)` and its `TargetObject` is `<TargetSchema>.v_<TargetTable>_z_Interface`.

## Parameters and defaults

```text
@PublicationID int
@FullTableName nvarchar(256)
@ConfigID int = null output
@NeedInitialize bit = 0 output
@UpdateAndInitializeWhenNeeded bit = 1
@Activate bit = 1
@SyncMethod varchar(100) = 'RowVersion'
@SourceDatabaseName sysname = null
@UseVarcharDateTime bit = 0
@AlternatePrimaryKey varchar(3000) = null
@GenerateInitializationScript bit = 1
@TargetTableName nvarchar(256) = null
@InitDeltaIntervalInSecond int = null
```

- `@PublicationID`: Existing publication in `z.SyncPublication`.
- `@FullTableName`: Source table name resolved in `@SourceDatabaseName` (or the publication's source database).
- `@ConfigID`: Output parameter returning the created or updated `ConfigID`.
- `@NeedInitialize`: In/out flag. Set to `1` for new configs, or on update when the caller passes `@NeedInitialize = 1` or when `@UpdateAndInitializeWhenNeeded = 1` and the generated config changed (which also deletes `z.SyncProgress` for `@ConfigID` so the next run re-initializes).
- `@Activate`: Sets `z.SyncConfig.IsActive` (`1` by default).
- `@SourceDatabaseName`: Optional local source database override. When `null`, loaded from the publication's source connection (which must have `ConnectionString is null`).
- `@UseVarcharDateTime`: When `1`, formats `datetime*` and `time*` columns as `varchar(100)` using style `121` in both source queries and generated target scripts.
- `@AlternatePrimaryKey`: Comma-separated column list overriding the physical primary key for merge matching (listed computed columns are also retained in the source projection).
- `@GenerateInitializationScript`: When `1` (default), generates and stores the 4 target deployment scripts (`ScriptOrder` 1–4: schema, table, interface view, trigger) in `z.SyncSubscriptionInitializationScript`.
- `@TargetTableName`: Optional 1- or 2-part target name (`[Schema].[Table]` or `[Table]`, without database or server qualifiers). Defaults to the source schema and table name.
- `@InitDeltaIntervalInSecond`: Optional opt-in interleaved delta interval in seconds between initialization batches. Defaults to `0` (disabled; serialized init then delta) for new configs; when `null` on an update, preserves the existing value without triggering re-initialization.

## Results and side effects

No result set. Sets `@ConfigID` and `@NeedInitialize` output parameters.

- Inserts (with `BatchSize = 1500` and `ConfigID` from `z.SeqSyncConfig`) or updates `z.SyncConfig`.
- Conditionally deletes `z.SyncProgress` for `@ConfigID` when re-initialization is triggered.
- Merges `z.SyncSubscriptionInitializationScript` when `@GenerateInitializationScript = 1`.
- Enables Change Tracking or Change Data Capture on the source table for `ChangeTracking` or `ChangeDataCapture` methods.
- Throws error `50000` when `@SyncMethod` is unsupported, `z.SyncFilter` has not been seeded, `@PublicationID` is not found, the source connection is remote (`ConnectionString is not null`), the source table is missing, `@TargetTableName` is invalid, the generated `v_<Table>_z_Interface` name exceeds 256 characters, or `RowVersion` is requested without an indexed `rowversion`/`timestamp` column.

## Transactions, permissions, and limits

Sets `nocount, xact_abort on`. Source inspection, script generation, and CT/CDC enablement occur before the explicit transaction (`begin tran` ... `commit`) that updates `z.SyncConfig`, `z.SyncProgress`, and `z.SyncSubscriptionInitializationScript`.

Supports only local same-instance source databases. Seed `z.SyncFilter` with `z.usp_DataInitialization_SyncFilter` before calling.

Requires `SELECT`/`INSERT`/`UPDATE` on `z.SyncConfig`, `DELETE` on `z.SyncProgress`, `SELECT`/`INSERT`/`UPDATE`/`DELETE` on `z.SyncSubscriptionInitializationScript`, `UPDATE` on `z.SeqSyncConfig`, `SELECT` on `z.SyncFilter`, `z.SyncPublication`, and `z.SyncConnection`, `EXECUTE` on the helper procedures/functions listed below, and source-table metadata (plus CT/CDC enablement) permissions.

## Example

```sql
declare @ConfigID int, @NeedInitialize bit = 0;

exec z.usp_SyncGenerateConfig
	@PublicationID = 1,
	@FullTableName = N'dbo.Orders',
	@SyncMethod = 'ChangeTracking',
	@TargetTableName = N'stage.Orders',
	@ConfigID = @ConfigID output,
	@NeedInitialize = @NeedInitialize output;
```

## Dependencies

`z.SyncFilter`, `z.SyncPublication`, `z.SyncConnection`, `z.SyncConfig`, `z.SeqSyncConfig`, `z.SyncProgress`, `z.SyncSubscriptionInitializationScript`, `z.fn_SyncGetConfigName`, `z.fn_SyncGetChangeDataCaptureInstanceName`, `z.usp_SyncGetTableSchema`, `z.usp_SyncGenerateScripts`, `z.usp_SyncEnableChangeTracking`, `z.usp_SyncEnableChangeDataCapture`.
