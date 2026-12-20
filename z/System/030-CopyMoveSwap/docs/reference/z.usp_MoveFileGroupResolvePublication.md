# z.usp_MoveFileGroupResolvePublication

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveFileGroupResolvePublication.sql)

## Purpose and behavior

Internal helper for [z.usp_MoveFileGroupSync](z.usp_MoveFileGroupSync.md), [z.usp_MoveFileGroupCutover](z.usp_MoveFileGroupCutover.md), and [z.usp_MoveFileGroupCleanup](z.usp_MoveFileGroupCleanup.md) that validates and resolves a `MoveFileGroup` `z.SyncPublication`, its `Description` JSON, and its local same-instance target database.

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@ResolvedPubID int = null output
@PubDescription nvarchar(max) = null output
@TargetDatabase sysname = null output
```

- `@PublicationID`: Optional input publication ID. At least one of `@PublicationID` or `@PublicationName` must be supplied.
- `@PublicationName`: Optional input publication name.
- `@ResolvedPubID`: Optional `OUTPUT`. Resolved `z.SyncPublication.PublicationID`.
- `@PubDescription`: Optional `OUTPUT`. Resolved `z.SyncPublication.Description` JSON.
- `@TargetDatabase`: Optional `OUTPUT`. Resolved local target database name (`isnull(sc.DatabaseName, db_name())`).

## Results and side effects

- Returns no result set. Populates `@ResolvedPubID`, `@PubDescription`, and `@TargetDatabase`.
- Read-only; performs no data or schema modifications.
- Throws error `50000` if neither `@PublicationID` nor `@PublicationName` is supplied, if the publication does not exist or the two selectors disagree, if `Description` JSON does not have `$.Kind = 'MoveFileGroup'`, if the publication uses a remote `ConnectionString` or mismatched source/target connections, or if `@TargetDatabase` is not online and accessible.

## Transactions, permissions, and limits

- **Internal helper**: Intended to be called by `z.usp_MoveFileGroupSync`, `z.usp_MoveFileGroupCutover`, and `z.usp_MoveFileGroupCleanup`, not directly by end users.
- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Read-only; no transaction requirements.
- **Permissions**: Requires `SELECT` on `z.SyncPublication` and `z.SyncConnection`, and access to `@TargetDatabase` (`has_dbaccess`).

## Dependencies

`z.SyncConnection`, `z.SyncPublication`.
