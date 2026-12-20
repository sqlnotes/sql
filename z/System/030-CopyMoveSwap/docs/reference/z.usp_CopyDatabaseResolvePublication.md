# z.usp_CopyDatabaseResolvePublication

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyDatabaseResolvePublication.sql)

## Purpose and behavior

Internal helper for [z.usp_CopyDatabaseSync](z.usp_CopyDatabaseSync.md), [z.usp_CopyDatabaseFinalize](z.usp_CopyDatabaseFinalize.md), and [z.usp_CopyDatabaseCleanup](z.usp_CopyDatabaseCleanup.md) that validates and resolves a `CopyDatabase` `z.SyncPublication`, its `Description` JSON, and its distinct local source and target databases.

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@ResolvedPubID int = null output
@PubDescription nvarchar(max) = null output
@SourceDatabase sysname = null output
@TargetDatabase sysname = null output
```

- `@PublicationID`: Optional input publication ID. At least one of `@PublicationID` or `@PublicationName` must be supplied.
- `@PublicationName`: Optional input publication name.
- `@ResolvedPubID`: Optional `OUTPUT`. Resolved `z.SyncPublication.PublicationID`.
- `@PubDescription`: Optional `OUTPUT`. Resolved `z.SyncPublication.Description` JSON.
- `@SourceDatabase`: Optional `OUTPUT`. Resolved local source database name (`isnull(sc.DatabaseName, db_name())`).
- `@TargetDatabase`: Optional `OUTPUT`. Resolved local target database name (`isnull(tc.DatabaseName, db_name())`).

## Results and side effects

- Returns no result set. Populates `@ResolvedPubID`, `@PubDescription`, `@SourceDatabase`, and `@TargetDatabase`.
- Read-only; performs no data or schema modifications.
- Throws error `50000` if neither `@PublicationID` nor `@PublicationName` is supplied, if the publication does not exist or the two selectors disagree, if `Description` JSON does not have `$.Kind = 'CopyDatabase'`, if either connection specifies a remote `ConnectionString`, if source and target are missing or identical, or if either database is not online and accessible.

## Transactions, permissions, and limits

- **Internal helper**: Intended to be called by `z.usp_CopyDatabaseSync`, `z.usp_CopyDatabaseFinalize`, and `z.usp_CopyDatabaseCleanup`, not directly by end users.
- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Read-only; no transaction requirements.
- **Permissions**: Requires `SELECT` on `z.SyncPublication` and `z.SyncConnection`, and access to `@SourceDatabase` and `@TargetDatabase` (`has_dbaccess`).

## Dependencies

`z.SyncConnection`, `z.SyncPublication`.
