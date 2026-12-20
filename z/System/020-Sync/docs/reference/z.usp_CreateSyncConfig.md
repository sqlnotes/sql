# z.usp_CreateSyncConfig

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CreateSyncConfig.sql)

## Purpose and behavior

Creates a new sync configuration in `z.SyncConfig` or updates an existing one matched by `@Name`, synchronizes its lifecycle hook scripts in `z.SyncConfigEvent`, and optionally resets progress and history. Use this procedure when registering custom sync configurations directly rather than generating them from a source table with `z.usp_SyncGenerateConfig`.

If `@PublicationID` is omitted, the procedure resolves or creates the publication by `@PublicationName` via `z.usp_CreateSyncPublisher`. Event script parameters are synchronized as a complete set for the config: any non-null script is inserted or updated in `z.SyncConfigEvent`, and any omitted or `null` event parameter removes an existing script for that `(ExecutionSide, EventType)` slot.

## Parameters and defaults

```text
@PublicationID int = null output
@PublicationName nvarchar(128) = null
@Name nvarchar(300)
@InitializationScript nvarchar(max) = null
@FilterID int
@FilteredScript nvarchar(max)
@Param1 sql_variant = null
@Param2 sql_variant = null
@TargetObject nvarchar(256)
@BatchSize int = 1500
@IsActive bit = 1
@ClearProgress int = 0
@ConfigID int = null output
@Description nvarchar(max) = null
@ControllerPreExecutionScript nvarchar(max) = null
@ControllerPreBatchScript nvarchar(max) = null
@ControllerPostBatchScript nvarchar(max) = null
@ControllerPostExecutionScript nvarchar(max) = null
@SourcePreExecutionScript nvarchar(max) = null
@SourcePreBatchScript nvarchar(max) = null
@SourcePostBatchScript nvarchar(max) = null
@SourcePostExecutionScript nvarchar(max) = null
@TargetPreExecutionScript nvarchar(max) = null
@TargetPreBatchScript nvarchar(max) = null
@TargetPostBatchScript nvarchar(max) = null
@TargetPostExecutionScript nvarchar(max) = null
@InitDeltaIntervalInSecond int = 0
```

- `@PublicationID` / `@PublicationName`: At least one must be supplied. When `@PublicationID` is `null`, `@PublicationName` is passed to `z.usp_CreateSyncPublisher` and the resulting ID is returned in `@PublicationID`.
- `@Name`: Unique configuration name used to decide whether to insert or update.
- `@ClearProgress`: Controls cleanup of `z.SyncProgress` and `z.SyncHistory` for the config:
  - `0` (default): Preserve existing progress and history.
  - `1`: Always delete progress and history rows for `@ConfigID`.
  - `2`: Delete progress and history rows only on an update where `InitializationScript`, `FilteredScript`, `FilterID`, `TargetObject`, `PublicationID`, `Param1`, `Param2`, or any `z.SyncConfigEvent` row changed.
- `@ConfigID`: Output parameter returning the existing or newly allocated `ConfigID`.
- `@InitDeltaIntervalInSecond`: Opt-in interval in seconds for interleaved delta passes between initialization batches (`0` by default, which disables interleaving for serialized initialization followed by delta). Updating this setting does not trigger `@ClearProgress = 2`.

## Results and side effects

No result set. Sets `@PublicationID` and `@ConfigID` output parameters.

- Inserts a row into `z.SyncConfig` (allocating `ConfigID` from `z.SeqSyncConfig`) or updates the matching row by `@Name`.
- Merges all 12 `(ExecutionSide, EventType)` hook slots in `z.SyncConfigEvent`.
- Conditionally deletes rows for `@ConfigID` from `z.SyncProgress` and `z.SyncHistory` according to `@ClearProgress`.
- Throws error `50000` if both `@PublicationID` and `@PublicationName` are `null`.

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and wraps all changes in an explicit transaction (`begin tran` ... `commit`). Updating an existing config replaces its entire set of event scripts; re-supply any hook scripts you want to keep.

Requires `SELECT`/`INSERT`/`UPDATE` on `z.SyncConfig`, `SELECT`/`INSERT`/`UPDATE`/`DELETE` on `z.SyncConfigEvent`, `DELETE` on `z.SyncProgress` and `z.SyncHistory`, `UPDATE` on `z.SeqSyncConfig`, and `EXECUTE` on `z.usp_CreateSyncPublisher` when resolving by `@PublicationName`.

## Example

```sql
declare @PublicationID int, @ConfigID int;

exec z.usp_CreateSyncConfig
	@PublicationName = N'ReportingSync',
	@PublicationID = @PublicationID output,
	@Name = N'Sales.Orders',
	@InitializationScript = N'select OrderID, Amount from dbo.Orders;',
	@FilterID = 4,
	@FilteredScript = N'select OrderID, Amount from dbo.Orders;',
	@TargetObject = N'dbo.v_Orders_z_Interface',
	@ClearProgress = 2,
	@ConfigID = @ConfigID output;
```

## Dependencies

`z.usp_CreateSyncPublisher`, `z.SeqSyncConfig`, `z.SyncConfig`, `z.SyncConfigEvent`, `z.SyncProgress`, `z.SyncHistory`.
