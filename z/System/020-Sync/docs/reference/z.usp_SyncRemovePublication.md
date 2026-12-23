# z.usp_SyncRemovePublication

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncRemovePublication.sql)

## Purpose and behavior

Removes a Sync publication from [z.SyncPublication](z.SyncPublication.md) together with all of its child metadata:

- [z.SyncSubscriptionInitializationScript](z.SyncSubscriptionInitializationScript.md)
- [z.SyncConfigEvent](z.SyncConfigEvent.md)
- [z.SyncProgress](z.SyncProgress.md)
- [z.SyncHistory](z.SyncHistory.md)
- [z.SyncConfig](z.SyncConfig.md)
- [z.SyncPublication](z.SyncPublication.md)

Shared parent tables ([z.SyncConnection](z.SyncConnection.md), [z.SyncFilter](z.SyncFilter.md)) and any source or target database objects (such as Change Tracking, Change Data Capture, tables, views, or triggers) are left untouched.

When both `@PublicationID` and `@PublicationName` are supplied, `@PublicationID` takes precedence and `@PublicationName` is ignored (no mismatch check and no fallback to `@PublicationName` if `@PublicationID` does not exist). If no matching publication exists, the procedure succeeds as a no-op. Inactive publications (`IsActive = 0`), publications with zero configs, and publications referencing remote `ConnectionString` endpoints can all be removed.

Before deleting any rows, the procedure checks [z.v_SyncPublication](z.v_SyncPublication.md) (`IsRunning`) to verify that neither the publication (`z.SyncPublication:<PublicationID>`) nor any of its configs (`z.Sync:<ConfigID>`) currently holds a Sync semaphore—on another session or on the calling session—and then acquires transaction-scoped semaphores for them so a concurrent sync cannot start during removal.

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
```

- `@PublicationID`: Publication identifier to remove. When supplied, takes precedence over `@PublicationName`.
- `@PublicationName`: Publication name to remove (leading and trailing whitespace is trimmed). Used only when `@PublicationID` is `NULL`.

## Results and side effects

No result set.

- Deletes all child metadata (including `z.SyncHistory` for the publication's configs) and the `z.SyncPublication` row atomically.
- Returns cleanly without error when no matching publication exists.
- Throws error `50000` when:
  - Both `@PublicationID` and `@PublicationName` are `NULL` or blank.
  - The publication currently holds `z.SyncPublication:<PublicationID>` on any session (including the calling session).
  - Any config in the publication currently holds `z.Sync:<ConfigID>` on any session (including the calling session).

## Transactions, permissions, and limits

- **Standalone vs. caller transactions**: Sets `nocount, xact_abort on`. When called outside a transaction (`@@trancount = 0`), manages its own transaction and rolls back on error (automatically releasing all acquired transaction semaphores). When called inside an existing caller transaction (`@@trancount > 0`), participates in the caller's transaction so acquired transaction semaphores remain held until the caller commits or rolls back; because `xact_abort on` is active, any error (including an active-sync rejection) transitions the caller's transaction to uncommittable (`xact_state() = -1`), so the caller must roll back (which reverts all changes and releases all acquired semaphores).
- **Permissions**: Requires `SELECT` on `z.v_SyncPublication`, `SELECT` and `DELETE` on `z.SyncPublication`, `z.SyncConfig`, `z.SyncConfigEvent`, `z.SyncProgress`, `z.SyncHistory`, and `z.SyncSubscriptionInitializationScript`, plus `EXECUTE` on `z.usp_AcquireSemaphore`.

## Example

```sql
-- Remove by publication name
exec z.usp_SyncRemovePublication @PublicationName = N'SalesToReporting';

-- Remove by publication ID (if both parameters are passed, @PublicationID is used)
exec z.usp_SyncRemovePublication @PublicationID = 42;
```

## Dependencies

`z.v_SyncPublication`, `z.SyncPublication`, `z.SyncConfig`, `z.SyncConfigEvent`, `z.SyncProgress`, `z.SyncHistory`, `z.SyncSubscriptionInitializationScript`, `z.usp_AcquireSemaphore`.
