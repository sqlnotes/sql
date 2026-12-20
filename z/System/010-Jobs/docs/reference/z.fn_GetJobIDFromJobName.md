# z.fn_GetJobIDFromJobName

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetJobIDFromJobName.sql)

## Purpose and behavior

Extracts a SQL Server Agent `uniqueidentifier` job ID from the `program_name` string of an active SQL Agent T-SQL job-step session (for example, `SQLAgent - TSQL JobStep (Job 0x<32 hex digits> : Step 1)`).

Despite the parameter name, `@JobName` is the session's `program_name` text from `sys.dm_exec_sessions`, not a friendly SQL Agent job name. The function strips the 29-character `SQLAgent - TSQL JobStep (Job ` prefix, takes the 34-character `0x<32 hex digits>` literal, converts it with `try_convert(binary(16), ..., 1)`, and casts the result to `uniqueidentifier`.

## Parameters and defaults

```text
@JobName nvarchar(128)
```

- `@JobName`: Session `program_name` string to parse.

## Results and side effects

Returns `uniqueidentifier` (scalar). No writes or side effects.

- Returns the extracted `uniqueidentifier` when `@JobName` contains a valid 32-hex-digit `0x...` job ID starting at character position 30.
- Returns `NULL` when `@JobName` is `NULL`, unrecognized, or malformed.

## Transactions, permissions, and limits

- Read-only scalar function with no transaction or DMV access of its own.
- Relies on the fixed `SQLAgent - TSQL JobStep (Job 0x...` format; non-T-SQL Agent step formats or custom application names return `NULL`.

## Example

```sql
select	s.session_id,
		z.fn_GetJobIDFromJobName(s.program_name) JobID
from sys.dm_exec_sessions s
where s.program_name like N'SQLAgent - TSQL JobStep (Job 0x%';
```

## Dependencies

Built-in string and conversion functions only.
