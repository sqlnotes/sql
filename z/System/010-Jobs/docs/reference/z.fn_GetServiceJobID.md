# z.fn_GetServiceJobID

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetServiceJobID.sql)

## Purpose and behavior

Looks up the SQL Server Agent `job_id` for a database-scoped service job owned by the current database. Pass the unprefixed service name in `@Name`; the function builds the full `z_(DatabaseName)_Name` identity via [z.fn_GetServiceJobName](z.fn_GetServiceJobName.md) and queries `msdb.dbo.sysjobs`.

## Parameters and defaults

```text
@Name nvarchar(255)
```

- `@Name`: Unprefixed service name (without `z_(DatabaseName)_`).

## Results and side effects

Returns `uniqueidentifier` (scalar). No writes or side effects.

- Returns the matching `msdb.dbo.sysjobs.job_id` when a visible job with the computed name exists.
- Returns `NULL` when `@Name` is `NULL` or no visible matching job exists.

## Transactions, permissions, and limits

- Read-only scalar function; does not elevate permissions.
- Visibility of rows in `msdb.dbo.sysjobs` depends on the caller's `msdb` role membership (`SQLAgentUserRole`, `SQLAgentReaderRole`, `SQLAgentOperatorRole`, or `sysadmin`).
- Uses the same 128-character truncation rule as [z.fn_GetServiceJobName](z.fn_GetServiceJobName.md), so two long names with the same truncated prefix resolve to the same job ID.

## Example

```sql
select z.fn_GetServiceJobID(N'Daily processing') JobID;
```

## Dependencies

[z.fn_GetServiceJobName](z.fn_GetServiceJobName.md), `msdb.dbo.sysjobs`.
