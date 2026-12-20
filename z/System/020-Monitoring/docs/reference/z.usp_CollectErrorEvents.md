# z.usp_CollectErrorEvents

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CollectErrorEvents.sql)

## Purpose and behavior

Reads the running `SchemaZ Error Events` Extended Events ring-buffer target, decodes `error_reported` events via [z.fn_ExtractErrorEvent](z.fn_ExtractErrorEvent.md), deduplicates by `(EventDateUTC, EventName, EventSequence)`, and appends unseen rows into [z.ErrorEvent](z.ErrorEvent.md).

Before querying the ring buffer, the procedure calls [z.usp_CreateErrorEventSession](z.usp_CreateErrorEventSession.md) so a missing server session is created and a stopped session is started automatically. If the running session has no `ring_buffer` target or no dispatched events yet, the procedure returns without inserting rows. Existing stored events are preserved; collection performs no retention deletion or alert delivery.

## Parameters and defaults

None.

## Results and side effects

No result set.

- Ensures the `SchemaZ Error Events` server Extended Events session exists and is running.
- Inserts deduplicated rows into [z.ErrorEvent](z.ErrorEvent.md) for any event key not already stored.
- Throws error `51000` if the exclusive collection lock cannot be acquired within 10 seconds.

## Transactions, permissions, and limits

- **Transaction and locking**: Uses `SET TRANSACTION ISOLATION LEVEL READ COMMITTED` and opens a transaction around its insert, acquiring an exclusive transaction-owned semaphore (`z.usp_CollectErrorEvents`, `@TotalCount = 1`, `@LockTimeout = 10000`) to serialize concurrent collector calls in the destination database. Existing caller transactions are allowed: a successful call balances its own `BEGIN TRAN` / `COMMIT` and leaves the outer transaction open (holding the lock until the outer transaction ends). On error, `CATCH` rolls back the entire active transaction (including outer caller work) and rethrows.
- **Permissions**: Requires `INSERT` and `SELECT` on `z.ErrorEvent`, `EXECUTE` on `z.usp_CreateErrorEventSession` and `z.usp_AcquireSemaphore`, server event-session create/start privileges when needed, and DMV visibility (`VIEW SERVER STATE` on SQL Server 2019; `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022+).
- **Ring-buffer limits**: Reading `target_data` does not clear the ring buffer, and repeat polls skip already-stored keys. However, the 4096-KB ring buffer can overwrite older events between polls, `ALLOW_SINGLE_EVENT_LOSS` permits loss, and SQL Server's 4-MB XML conversion ceiling can omit buffered events. See [Architecture and troubleshooting](../architecture.md#operational-limits-and-troubleshooting).

## Example

```sql
exec z.usp_CollectErrorEvents;

select top (20) EventDateUTC, ErrorNumber, Severity, DatabaseName, ErrorMessage
from z.ErrorEvent
order by EventDateUTC desc;
```

## Dependencies

[z.usp_CreateErrorEventSession](z.usp_CreateErrorEventSession.md), [z.fn_ExtractErrorEvent](z.fn_ExtractErrorEvent.md), [z.ErrorEvent](z.ErrorEvent.md), `z.usp_AcquireSemaphore`, `sys.dm_xe_sessions`, `sys.dm_xe_session_targets`.
