# z.usp_ReleaseSemaphore

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_ReleaseSemaphore.sql)

## Purpose and behavior

Releases a semaphore slot previously reserved by [z.usp_AcquireSemaphore](z.usp_AcquireSemaphore.md) in the current database, allowing another cooperating session to acquire that slot. Call it from the same connection that acquired the semaphore.

The procedure releases all lock references held by `@LockOwner` on the native slot resource `<slot>-<SemaphoreName>` and then releases the `Shared` marker lock on `z.Semaphore:<SemaphoreName>` for `@LockOwner`. If both `Session` and `Transaction` scopes on the same connection hold the same slot, releasing one scope leaves the other scope's hold intact.

If `@SemaphoreName` is `null` or blank, `@Slot` is `null` or nonpositive, `@LockOwner = 'Transaction'` with `@@trancount = 0`, or the requested owner holds no lock on the specified slot, the procedure succeeds as a no-op and returns `0` without changing either scope.

## Parameters and defaults

```text
@SemaphoreName nvarchar(200)
@SuppressException bit = 0
@Slot int = 1
@LockOwner varchar(32) = 'Transaction'
```

- `@SemaphoreName`: Name of the semaphore to release. `null` or blank returns `0`.
- `@SuppressException`: When `0` (default), caught exceptions during release are rethrown. When `1`, caught exceptions are printed using [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) and the procedure returns `-999`.
- `@Slot`: Positive slot number returned by [z.usp_AcquireSemaphore](z.usp_AcquireSemaphore.md). Defaults to `1`. For multi-slot semaphores, pass the positive slot returned by acquire.
- `@LockOwner`: Lock ownership scope to release — `'Transaction'` (default) or `'Session'`. Pass `'Session'` to release a session-owned permit.

## Results and side effects

No result set. Integer return values:

- **`0`**: Slot and marker released, or no-op (blank/null name, nonpositive/null slot, no active transaction for `'Transaction'` owner, or slot not held by `@LockOwner`).
- **Negative status from `sys.sp_releaseapplock`**: Returned directly when a native release call returns a negative code.
- **`-999`**: Returned when an exception is caught and `@SuppressException = 1` (the formatted error message is printed).

Throws error `50000` if `@LockOwner` is `null` or neither `'Transaction'` nor `'Session'`.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on`. Leaves the caller's transaction open and does not start or roll back a transaction.
- **Same-connection requirement**: Must be called on the connection that holds the lock; SQL Server does not permit one session to release another session's application lock.
- **Upgrade note**: Update `Session` callers to pass `@LockOwner = 'Session'` and regenerate existing [AsyncChannel activators](../../020-AsyncChannel/docs/usage.md) before resuming channel processing.
- **Permissions**: Callers need `EXECUTE` on `z.usp_ReleaseSemaphore`, [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md), and `sys.sp_releaseapplock`.

## Example

```sql
-- Release a single-slot transaction-owned semaphore
exec z.usp_ReleaseSemaphore @SemaphoreName = N'OrderRebuild';

-- Release a specific slot of a session-owned semaphore in a CATCH handler
exec z.usp_ReleaseSemaphore
	@SemaphoreName = N'NightlyReportExport',
	@SuppressException = 1,
	@Slot = @Slot,
	@LockOwner = 'Session';
```

## Dependencies

[z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md), `sys.sp_releaseapplock`, `applock_mode`.
