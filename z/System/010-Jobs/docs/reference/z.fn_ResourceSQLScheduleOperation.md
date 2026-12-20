# z.fn_ResourceSQLScheduleOperation

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_ResourceSQLScheduleOperation.sql)

## Purpose and behavior

Returns the shared application-lock resource name used to serialize job and schedule definition, removal, and orphan-cleanup operations within the current database.

[z.usp_CreateSchedule](z.usp_CreateSchedule.md), [z.usp_CreateServiceJob](z.usp_CreateServiceJob.md), [z.usp_RemoveServiceJob](z.usp_RemoveServiceJob.md), and [z.usp_RemoveOrphanedSchedule](z.usp_RemoveOrphanedSchedule.md) pass this name to `z.usp_AcquireSemaphore` (`@LockOwner = 'Transaction'`, `@LockTimeout = 15000`) so concurrent metadata changes in the same database do not race.

## Parameters and defaults

None.

## Results and side effects

Returns `nvarchar(100)` (scalar) with the constant value `N'z.fn_ResourceSQLScheduleOperation'`.

- Identifies the lock resource only; calling this function does not acquire or release any lock.

## Transactions, permissions, and limits

- Read-only scalar function with no external dependencies.
- Because `sp_getapplock` is scoped to the current database, each database serializes its own job and schedule operations independently.

## Example

```sql
select z.fn_ResourceSQLScheduleOperation() LockResourceName;
```

## Dependencies

None.
