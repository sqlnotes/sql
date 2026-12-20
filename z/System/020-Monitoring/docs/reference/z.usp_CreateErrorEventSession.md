# z.usp_CreateErrorEventSession

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CreateErrorEventSession.sql)

## Purpose and behavior

Idempotently creates the server-scoped `SchemaZ Error Events` Extended Events session if absent and starts it if stopped. Invoked automatically by [z.usp_CollectErrorEvents](z.usp_CollectErrorEvents.md), or called directly to prepare the session ahead of polling.

When creating the session, it captures `sqlserver.error_reported` where `severity > 10` across all databases, collecting `collect_system_time`, `event_sequence`, `client_app_name`, `client_hostname`, `context_info`, `database_name`, `server_instance_name`, `session_server_principal_name`, and `sql_text` actions into a `package0.ring_buffer` target (`MAX_MEMORY = 4096` KB). Session options are `MAX_MEMORY = 4096 KB`, `EVENT_RETENTION_MODE = ALLOW_SINGLE_EVENT_LOSS`, `MAX_DISPATCH_LATENCY = 30 SECONDS`, `MAX_EVENT_SIZE = 0 KB`, `MEMORY_PARTITION_MODE = NONE`, `TRACK_CAUSALITY = OFF`, and `STARTUP_STATE = ON`.

If a session named `SchemaZ Error Events` already exists, its definition is preserved without reconciling events, predicates, or target settings; if stopped, it is started.

## Parameters and defaults

None.

## Results and side effects

No result set.

- Creates `SchemaZ Error Events` on the server if missing.
- Starts `SchemaZ Error Events` if not currently running in `sys.dm_xe_sessions`.
- Rechecks session existence/running state in `CATCH` to tolerate concurrent create/start races, rethrowing if the target state was not reached or if the error altered `@@trancount` or left the transaction uncommittable (`xact_state() = -1`).

## Transactions, permissions, and limits

- **Permissions**: Requires `ALTER ANY EVENT SESSION` on SQL Server 2019, or the granular `CREATE ANY EVENT SESSION` / `ALTER ANY EVENT SESSION ENABLE` permissions on SQL Server 2022 and later, plus catalog visibility on `sys.server_event_sessions` and `sys.dm_xe_sessions`.
- **Existing definitions**: Does not repair or overwrite an existing `SchemaZ Error Events` session.
- **Ring-buffer volatility**: Stopping the session discards buffered events; the 4096-KB ring buffer and 4-MB XML conversion ceiling can still drop or truncate events under heavy error volume. See Microsoft's [CREATE EVENT SESSION reference](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-event-session-transact-sql) and [ring_buffer target documentation](https://learn.microsoft.com/en-us/sql/relational-databases/extended-events/targets-for-extended-events-in-sql-server).

## Example

```sql
exec z.usp_CreateErrorEventSession;
```

## Dependencies

`sys.server_event_sessions`, `sys.dm_xe_sessions`.
