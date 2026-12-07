# z.usp_DataInitialization_SyncConnection

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_DataInitialization_SyncConnection.sql)

## Purpose and behavior

Seeds the default local connection (`ConnectionID = 1`, `Name = N'local'`) in `z.SyncConnection`. Publications created with default connection IDs (`@SourceConnectionID = 1`, `@TargetConnectionID = 1`) reference this row for same-instance synchronization.

The procedure is idempotent: if `ConnectionID = 1` already exists, the existing row is left unchanged.

## Parameters and defaults

None.

## Results and side effects

No result set. Executes a `MERGE ... WITH (HOLDLOCK)` into `z.SyncConnection` that inserts `(1, N'local')` only when `ConnectionID = 1` is missing.

## Transactions, permissions, and limits

Sets `nocount, xact_abort on`. Runs as a single atomic `MERGE` statement with `HOLDLOCK` and starts no explicit transaction. Safe to run repeatedly during installation or redeployment.

Requires `SELECT` and `INSERT` permissions on `z.SyncConnection`.

## Example

```sql
exec z.usp_DataInitialization_SyncConnection;
```

## Dependencies

`z.SyncConnection`.
