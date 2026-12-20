# z.usp_GeneralHourlyMaintenance

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_GeneralHourlyMaintenance.sql)

## Purpose and behavior

Runs all schema-`z` hourly general-maintenance procedures sequentially in the current database through [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md). The `General Hourly Maintenance` SQL Agent job created by [z.usp_CreateServiceJob_System](z.usp_CreateServiceJob_System.md) calls this procedure every hour.

It invokes [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md) with `@SchemaNames = N'z'`, `@ProcedureNames = N'usp!_GeneralHourlyMaintenance%'`, and `@ExcludedProcedureNames = N'usp!_GeneralHourlyMaintenance'`, executing each matching subsystem maintenance procedure (such as [z.usp_GeneralHourlyMaintenance_System](z.usp_GeneralHourlyMaintenance_System.md)) in name order.

## Parameters and defaults

None.

## Results and side effects

No direct result set. Executes every schema-`z` procedure named `usp_GeneralHourlyMaintenance*` (excluding itself) with no arguments. Caught execution errors in individual maintenance procedures are rolled back, collected, and printed after the scan while remaining procedures continue.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount, xact_abort on`. Call from a session without an enclosing transaction; each individual maintenance procedure manages its own transactions.
- **Concurrency**: Inherits [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md) per-procedure session semaphore protection, so overlapping hourly runs skip any maintenance procedure currently running in another session.
- **Permissions**: Requires `EXECUTE` on `z.usp_GeneralHourlyMaintenance`, [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md), and every discovered `z.usp_GeneralHourlyMaintenance*` procedure, plus the permissions required by each maintenance routine.

## Example

```sql
exec z.usp_GeneralHourlyMaintenance;
```

## Dependencies

[z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md). Invoked by the job created by [z.usp_CreateServiceJob_System](z.usp_CreateServiceJob_System.md).
