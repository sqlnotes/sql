# z.usp_MoveEnsurePublication

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveEnsurePublication.sql)

## Purpose and behavior

Internal helper for [z.usp_MoveTablePrepare](z.usp_MoveTablePrepare.md) and [z.usp_MoveFileGroupPrepare](z.usp_MoveFileGroupPrepare.md) that resolves or registers the local same-instance `z.SyncConnection` and resolves, validates, reactivates (when idle), or creates the target `z.SyncPublication`.

Execution flow:

1. For the local host database (`db_id(@TargetDatabase) = db_id()`), ensures `ConnectionID = 1` (`local`) exists and is active. For another database on the same instance, reuses an active `z.SyncConnection` row (`ConnectionString is null`, exact `DatabaseName` match) or registers a new one.
2. Looks up an existing `z.SyncPublication` by `@PublicationID` or `@PublicationName` with `UPDLOCK, HOLDLOCK`.
3. Validates compatibility: `MoveFileGroup` publications must have `Description` JSON with `$.Kind = 'MoveFileGroup'` matching `@SourceFileGroup` and `@TargetFileGroup`; `MoveTable` publications must not contain non-swap or non-`ChangeTracking` configs.
4. If the publication is inactive (`IsActive = 0`), rejects reactivation if active configs remain or if historical configs exist on a different connection; otherwise reactivates it with `@ConnectionID` and `@NormalizedIsolation`. If active, verifies matching connection and rejects `'read uncommitted'` isolation.
5. If no matching publication exists, allocates `next value for z.SeqSyncPublication` (auto-generating `@PublicationName` with `@AutoNamePrefix` + GUID when `null`) and inserts a new active `z.SyncPublication` with `MaxInitializationTasks = 3`, `MaxIncrementalTasks = 3`, `SyncIntervalInSecond = 0`.

## Parameters and defaults

```text
@TargetDatabase sysname
@CampaignKind nvarchar(30)
@NormalizedIsolation varchar(32)
@AutoNamePrefix nvarchar(90)
@SourceFileGroup nvarchar(128) = null
@TargetFileGroup nvarchar(128) = null
@PublicationName nvarchar(128) = null output
@PublicationID int = null output
@ConnectionID int = null output
```

- `@TargetDatabase`: Required. Resolved local database name.
- `@CampaignKind`: Required. Campaign kind (`N'MoveTable'` or `N'MoveFileGroup'`).
- `@NormalizedIsolation`: Required. Validated isolation level string.
- `@AutoNamePrefix`: Required. Prefix used when auto-generating a publication name.
- `@SourceFileGroup`: Required when `@CampaignKind = N'MoveFileGroup'`; validated against existing `Description` JSON on reuse.
- `@TargetFileGroup`: Required when `@CampaignKind = N'MoveFileGroup'`; validated against existing `Description` JSON on reuse.
- `@PublicationName`: Optional `OUTPUT`. Input publication name or resolved/generated publication name.
- `@PublicationID`: Optional `OUTPUT`. Input publication ID or resolved/created publication ID.
- `@ConnectionID`: Optional `OUTPUT`. Resolved or newly registered `z.SyncConnection.ConnectionID`.

## Results and side effects

- Returns no result set. Populates `@PublicationName`, `@PublicationID`, and `@ConnectionID`.
- May insert into `z.SyncConnection` and insert or update `z.SyncPublication`.
- Throws error `50000` if `ConnectionID = 1` is inactive, if `@PublicationID` and `@PublicationName` conflict or do not exist, if a publication cannot be reused for the requested campaign kind/filegroups/connection, or if an active publication uses `'read uncommitted'`.

## Transactions, permissions, and limits

- **Internal helper**: Intended to be called by `z.usp_MoveTablePrepare` and `z.usp_MoveFileGroupPrepare`, not directly by end users.
- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Has no internal transaction control; participates in the caller's transaction if one is active.
- **Permissions**: Requires `SELECT`, `INSERT`, and `UPDATE` on `z.SyncConnection` and `z.SyncPublication`, `SELECT` on `z.SyncConfig`, `z.SyncFilter`, and `z.SyncProgress`, and `UPDATE` on `z.SeqSyncPublication`.

## Dependencies

`z.SeqSyncPublication`, `z.SyncConfig`, `z.SyncConnection`, `z.SyncFilter`, `z.SyncProgress`, `z.SyncPublication`.
