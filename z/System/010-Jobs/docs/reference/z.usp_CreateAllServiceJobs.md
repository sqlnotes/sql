# z.usp_CreateAllServiceJobs

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CreateAllServiceJobs.sql)

## Purpose and behavior

Runs every parameterless `z.usp_CreateServiceJob_*` procedure installed in schema `z` in name order and then calls [z.usp_RemoveOrphanedSchedule](z.usp_RemoveOrphanedSchedule.md) to remove unattached schedules owned by the current database.

Schema Z subsystems register their recurring SQL Server Agent jobs by defining procedures named `z.usp_CreateServiceJob_<Name>` that delegate to [z.usp_CreateServiceJob](z.usp_CreateServiceJob.md). Calling `z.usp_CreateAllServiceJobs` reconciles all of those jobs and cleans up any schedules left unattached by updated definitions.

## Parameters and defaults

None.

## Results and side effects

No result set.

- Invokes `z.usp_ExecuteProcedures @SchemaNames = N'z', @ProcedureNames = N'usp!_CreateServiceJob!_%'` (where `!` escapes `_`), executing each matching procedure in schema `z`.
- Calls `z.usp_RemoveOrphanedSchedule` with default parameters (`@AllOrphanedSchedules = 0`), deleting only unattached schedules belonging to the current database's prefix.
- Any error raised by an individual `z.usp_CreateServiceJob_*` procedure or by orphan cleanup aborts execution and propagates to the caller (`set xact_abort on`).

## Transactions, permissions, and limits

- Sets `nocount, xact_abort on`; does not open an outer transaction around all child procedures.
- Requires `EXECUTE` on `z.usp_ExecuteProcedures`, `z.usp_RemoveOrphanedSchedule`, and all `z.usp_CreateServiceJob_*` procedures, plus the `msdb` permissions required to create/update SQL Server Agent jobs and schedules.

## Example

```sql
exec z.usp_CreateAllServiceJobs;
```

## Dependencies

`z.usp_ExecuteProcedures`, [z.usp_RemoveOrphanedSchedule](z.usp_RemoveOrphanedSchedule.md), and any installed `z.usp_CreateServiceJob_*` procedures in schema `z`.
