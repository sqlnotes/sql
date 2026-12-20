# z.usp_CreateServiceJob_System

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CreateServiceJob_System.sql)

## Purpose and behavior

Creates or reconciles Schema Z's recurring hourly general-maintenance SQL Agent job through the Jobs module.

It invokes [z.usp_CreateServiceJob](../../010-Jobs/docs/reference/z.usp_CreateServiceJob.md) to configure the `General Hourly Maintenance` service job to execute `exec z.usp_GeneralHourlyMaintenance` every hour (`@IntradayFrequency = 'hour'`, `@IntradayInterval = 1`). New jobs are created enabled; an existing job keeps its current enabled state.

[z.usp_CreateAllServiceJobs](../../010-Jobs/docs/reference/z.usp_CreateAllServiceJobs.md) discovers and runs this procedure automatically during installation and updates.

## Parameters and defaults

None.

## Results and side effects

No result set. Creates or updates the `General Hourly Maintenance` SQL Agent job and its hourly schedule in `msdb`.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount, xact_abort on`. Job and schedule setup inside `msdb` is not wrapped in a single transaction.
- **Permissions**: The caller needs SQL Agent/`msdb` job and schedule management permissions, including permission for the default job owner assignment to `sa` performed by [z.usp_CreateServiceJob](../../010-Jobs/docs/reference/z.usp_CreateServiceJob.md).

## Example

```sql
exec z.usp_CreateServiceJob_System;
```

## Dependencies

[z.usp_CreateServiceJob](../../010-Jobs/docs/reference/z.usp_CreateServiceJob.md), [z.usp_GeneralHourlyMaintenance](z.usp_GeneralHourlyMaintenance.md).
