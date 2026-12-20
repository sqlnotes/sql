# z.usp_CollectLongRunningQueryEvents

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CollectLongRunningQueryEvents.sql)

## Purpose and behavior

Reads the running `SchemaZ Long Running Query Events` Extended Events ring-buffer target, decodes completion events (`rpc_completed`, `sql_batch_completed`, `sp_statement_completed`, `sql_statement_completed`) via [z.fn_ExtractLongRunningQueryEvent](z.fn_ExtractLongRunningQueryEvent.md), deduplicates by `(EventDateUTC, EventName, EventSequence)`, and appends unseen rows into [z.LongRunningQueryEvent](z.LongRunningQueryEvent.md).

Before querying the ring buffer, the procedure calls [z.usp_CreateLongRunningQueryEventSession](z.usp_CreateLongRunningQueryEventSession.md) so a missing server session is created and a stopped session is started automatically. If the running session has no `ring_buffer` target or no dispatched events yet, the procedure returns without inserting rows. Existing stored events are preserved; collection performs no retention deletion or alert delivery.

## Parameters and defaults

None.

## Results and side effects

No result set.

- Ensures the `SchemaZ Long Running Query Events` server Extended Events session exists and is running.
- Inserts deduplicated rows into [z.LongRunningQueryEvent](z.LongRunningQueryEvent.md) for any event key not already stored.
- Throws error `51000` if the exclusive collection lock cannot be acquired within 10 seconds.

## Transactions, permissions, and limits

- **Transaction and locking**: Uses `SET TRANSACTION ISOLATION LEVEL READ COMMITTED` and opens a transaction around its insert, acquiring an exclusive transaction-owned semaphore (`z.usp_CollectLongRunningQueryEvents`, `@TotalCount = 1`, `@LockTimeout = 10000`) to serialize concurrent collector calls in the destination database. Existing caller transactions are allowed: a successful call balances its own `BEGIN TRAN` / `COMMIT` and leaves the outer transaction open (holding the lock until the outer transaction ends). On error, `CATCH` rolls back the entire active transaction (including outer caller work) and rethrows.
- **Permissions**: Requires `INSERT` and `SELECT` on `z.LongRunningQueryEvent`, `EXECUTE` on `z.usp_CreateLongRunningQueryEventSession` and `z.usp_AcquireSemaphore`, server event-session create/start privileges when needed, and DMV visibility (`VIEW SERVER STATE` on SQL Server 2019; `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022+).
- **Ring-buffer limits**: Reading `target_data` does not clear the ring buffer, and repeat polls skip already-stored keys. However, the 4096-KB ring buffer can overwrite older events between polls, `ALLOW_SINGLE_EVENT_LOSS` permits loss, and SQL Server's 4-MB XML conversion ceiling can omit buffered events. See [Architecture and troubleshooting](../architecture.md#operational-limits-and-troubleshooting).

## Example

```sql
exec z.usp_CollectLongRunningQueryEvents;

select top (20) EventDateUTC, EventName, DurationInMS, CPU, LogicalReads, DatabaseName, SQLText
from z.LongRunningQueryEvent
order by EventDateUTC desc;
```

## Dependencies

[z.usp_CreateLongRunningQueryEventSession](z.usp_CreateLongRunningQueryEventSession.md), [z.fn_ExtractLongRunningQueryEvent](z.fn_ExtractLongRunningQueryEvent.md), [z.LongRunningQueryEvent](z.LongRunningQueryEvent.md), `z.usp_AcquireSemaphore`, `sys.dm_xe_sessions`, `sys.dm_xe_session_targets`.
