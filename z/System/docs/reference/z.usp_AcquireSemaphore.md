# z.usp_AcquireSemaphore

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_AcquireSemaphore.sql)

## Purpose and behavior

Reserves permission to perform a piece of shared work in the current database by acquiring one of `@TotalCount` capacity-limited slots using SQL Server application locks. Cooperating sessions pass the same `@SemaphoreName` to limit how many connections can enter an operation concurrently.

Each slot uses the native application-lock resource `<slot>-<SemaphoreName>` with an `Exclusive` lock, and once a slot is granted, the procedure also acquires a `Shared` marker lock on `z.Semaphore:<SemaphoreName>` in the requested `@LockOwner` scope.

Ownership and reacquisition rules:

- **Shared slot per connection**: `Session` and `Transaction` ownership on the same connection share one numbered slot. The slot becomes available to another connection only after both holds end.
- **Same-owner reacquisition**: If the requested `@LockOwner` already holds the `Shared` marker, the procedure locates the held slot and returns it without adding another lock reference. Only the outer caller should release a reacquired permit.
- **Cross-owner acquisition**: If only the other owner on the same connection holds the marker, the procedure adds an `Exclusive` hold for the requested `@LockOwner` on that same slot and a `Shared` marker for that owner on `z.Semaphore:<SemaphoreName>`.
- **Capacity exclusion**: If the connection already holds a slot outside the requested `1..@TotalCount` range, the procedure throws error `50000`. Release the original slot before reacquiring at a smaller capacity.
- **Polling across slots**: The procedure probes slots `1` through `@TotalCount` non-blockingly (`@LockTimeout = 0` on `sys.sp_getapplock`), pausing 4 milliseconds between full sweeps until a slot is acquired or `@LockTimeout` elapses.

## Parameters and defaults

```text
@SemaphoreName nvarchar(200)
@TotalCount int = 1
@LockOwner varchar(32) = 'Transaction'
@LockTimeout int = -1
```

- `@SemaphoreName`: Required nonempty name identifying the semaphore within the current database. Use a stable name and agreed capacity across cooperating callers.
- `@TotalCount`: Positive maximum number of concurrent holders allowed. Defaults to `1`.
- `@LockOwner`: Lock ownership scope — `'Transaction'` (default) or `'Session'`. A `'Transaction'` hold requires an active transaction and ends on commit or rollback. A `'Session'` hold ends on explicit release via [z.usp_ReleaseSemaphore](z.usp_ReleaseSemaphore.md) or physical disconnection.
- `@LockTimeout`: Wait limit in milliseconds. `0` performs one nonblocking attempt across the slot range; `-1` (default) waits indefinitely.

## Results and side effects

No result set. Capture the integer procedure return value and perform the protected work only when it is positive:

- **Positive integer (`1..@TotalCount`)**: The acquired slot number. Pass this slot to [z.usp_ReleaseSemaphore](z.usp_ReleaseSemaphore.md) when releasing a multi-slot semaphore.
- **`-1`**: Timed out without acquiring a slot.
- **Other negative values**: Native `sys.sp_getapplock` acquisition failure codes (for example, `-2` canceled, `-3` deadlock victim, `-999` validation/other error).

Validation errors throw error `50000`:

- Blank or `null` `@SemaphoreName`, or `null`/nonpositive `@TotalCount`.
- `@LockOwner` is `null` or neither `'Transaction'` nor `'Session'`.
- `@LockTimeout` is `null` or less than `-1`.
- `@LockOwner = 'Transaction'` when `@@trancount = 0`.
- Held slot falls outside the offered `@TotalCount` range.

If acquiring the `Shared` marker lock fails after acquiring the slot lock, the procedure releases the slot via [z.usp_ReleaseSemaphore](z.usp_ReleaseSemaphore.md) before returning or rethrowing.

## Transactions, permissions, and limits

- **Transactions**: The procedure sets `nocount on` and does not open or commit a transaction. When `@LockOwner = 'Transaction'`, the caller must already have an open transaction.
- **Database scope**: Semaphores coordinate callers within the same database only.
- **Interrupted calls**: If a client cancellation or disconnect interrupts execution before the returned slot reaches the caller, closing the physical connection releases any `Session`-owned slot.
- **Upgrade note**: Let active holders in both ownership scopes release or finish before replacing the semaphore helpers. Update `Session` callers to pass `@LockOwner = 'Session'` and regenerate existing [AsyncChannel activators](../../020-AsyncChannel/docs/usage.md) before resuming channel processing.
- **Permissions**: Callers need `EXECUTE` on `z.usp_AcquireSemaphore`, [z.usp_ReleaseSemaphore](z.usp_ReleaseSemaphore.md), and `sys.sp_getapplock`.

## Example

```sql
declare @Slot int;

exec @Slot = z.usp_AcquireSemaphore
	@SemaphoreName = N'NightlyReportExport',
	@TotalCount = 2,
	@LockOwner = 'Session',
	@LockTimeout = 5000;

if @Slot > 0
begin
	begin try
		-- Perform capacity-limited work here.
		select @Slot as AcquiredSlot;
	end try
	begin catch
		exec z.usp_ReleaseSemaphore
			@SemaphoreName = N'NightlyReportExport',
			@SuppressException = 1,
			@Slot = @Slot,
			@LockOwner = 'Session';
		throw;
	end catch;

	exec z.usp_ReleaseSemaphore
		@SemaphoreName = N'NightlyReportExport',
		@Slot = @Slot,
		@LockOwner = 'Session';
end;
```

## Dependencies

[z.usp_ReleaseSemaphore](z.usp_ReleaseSemaphore.md), `sys.sp_getapplock`, `applock_mode`.
