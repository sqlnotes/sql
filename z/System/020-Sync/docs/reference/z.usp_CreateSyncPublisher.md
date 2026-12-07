# z.usp_CreateSyncPublisher

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CreateSyncPublisher.sql)

## Purpose and behavior

Ensures a sync publication exists in `z.SyncPublication` for `@PublisherName` and returns its `PublicationID`. Call this procedure before registering configs with `z.usp_SyncGenerateConfig` or `z.usp_CreateSyncConfig` when you want to configure publication-level connections, concurrency limits, polling interval, or source isolation level.

If a publication with `@PublisherName` already exists, the procedure returns its existing `PublicationID` without modifying any columns on that row.

## Parameters and defaults

```text
@PublisherName nvarchar(128)
@PublisherID int = null output
@TargetConnectionID int = 1
@SourceConnectionID int = 1
@MaxInitializationTasks int = 3
@MaxIncrementalTasks int = 3
@SyncIntervalInSecond int = 30
@IsActive bit = 1
@Description nvarchar(max) = null
@SourceTransactionIsolationLevel varchar(32) = 'read uncommitted'
```

- `@PublisherName`: Unique publication name to look up or create.
- `@PublisherID`: Output parameter receiving the existing or newly allocated `PublicationID`.
- `@SourceConnectionID` / `@TargetConnectionID`: Connection IDs referencing `z.SyncConnection`. Both default to `1` (the built-in `local` connection seeded by `z.usp_DataInitialization_SyncConnection`).
- `@SourceTransactionIsolationLevel`: Isolation level applied on the source session during sync (defaults to `'read uncommitted'`).

## Results and side effects

No result set. Sets `@PublisherID` via the output parameter.

- When `@PublisherName` does not exist in `z.SyncPublication`, allocates a `PublicationID` from `z.SeqSyncPublication` and inserts a new row.
- When `@PublisherName` already exists, performs no writes and ignores the other input parameters.

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no explicit transaction of its own. The lookup and insert do not use an explicit lock hint, so concurrent creation of the same new `@PublisherName` relies on unique constraints on `z.SyncPublication`.

Requires `SELECT` and `INSERT` on `z.SyncPublication`, `UPDATE` on `z.SeqSyncPublication`, and valid rows in `z.SyncConnection` for `@SourceConnectionID` and `@TargetConnectionID`.

## Example

```sql
declare @PublicationID int;

exec z.usp_CreateSyncPublisher
	@PublisherName = N'LocalAnalytics',
	@PublisherID = @PublicationID output,
	@SourceConnectionID = 1,
	@TargetConnectionID = 1,
	@SourceTransactionIsolationLevel = 'read committed';
```

## Dependencies

`z.SyncPublication`, `z.SeqSyncPublication`, `z.SyncConnection`.
