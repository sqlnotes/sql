# z.usp_MoveFileGroupSync

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveFileGroupSync.sql)

## Purpose and behavior

Validates a `MoveFileGroup` `z.SyncPublication` via [z.usp_MoveFileGroupResolvePublication](z.usp_MoveFileGroupResolvePublication.md) and synchronizes all active prepared tables in the campaign outside any caller transaction by delegating to [z.usp_MoveTableSync](z.usp_MoveTableSync.md) (which runs the publication via [`z.usp_SyncPublication`](../../../020-Sync/docs/reference/z.usp_SyncPublication.md)).

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@RaiseError bit = 0
```

- `@PublicationID`: Target `MoveFileGroup` publication ID.
- `@PublicationName`: Target `MoveFileGroup` publication name.
- `@RaiseError`: Passed to `z.usp_MoveTableSync` (`0` default records errors in `z.SyncProgress` and continues; `1` raises summary error `50000` after the pass if any config failed).

## Results and side effects

- Returns no result set.
- Copies initial rows or incremental Change Tracking deltas for all active `'Prepared'` configs in the publication.
- Throws error `50000` when invoked inside an active transaction or with `IMPLICIT_TRANSACTIONS ON`, when the publication cannot be resolved or is not a `MoveFileGroup` publication, or when `@RaiseError = 1` and a config fails.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Rejects active caller transactions (`@@trancount > 0`) and `IMPLICIT_TRANSACTIONS ON` (`@@options & 2 = 2`).
- **Concurrency and SQL Server Agent**: Governed by `z.SyncPublication.MaxInitializationTasks` and `MaxIncrementalTasks` (default `3` each, using `010-Jobs` WorkerPool when total effective workers across both groups exceed `1`, or inline when `1`).
- **Permissions**: Requires `EXECUTE` on `z.usp_MoveFileGroupResolvePublication` and `z.usp_MoveTableSync`, plus the Sync permissions documented in [z.usp_MoveTableSync](z.usp_MoveTableSync.md).

## Example

```sql
exec z.usp_MoveFileGroupSync
	@PublicationName = N'MoveAppDB_OldToNew',
	@RaiseError = 1;
```

## Dependencies

`z.usp_MoveFileGroupResolvePublication`, `z.usp_MoveTableSync`.
