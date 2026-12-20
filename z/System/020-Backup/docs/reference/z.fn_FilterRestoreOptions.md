# z.fn_FilterRestoreOptions

[Backup](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_FilterRestoreOptions.sql)

## Purpose and behavior

Scalar helper function used by [z.usp_RestoreDatabaseGeneratePlan](z.usp_RestoreDatabaseGeneratePlan.md) (invoked via [z.usp_RestoreDatabase](z.usp_RestoreDatabase.md)) to strip procedure-managed top-level clauses from `@OtherRestoreOptions` while preserving remaining clauses verbatim.

It walks top-level comma-separated clauses while respecting single-quoted literals (`'...'`), bracketed identifiers (`[...]`), line comments (`--`), nested block comments (`/* ... */`), and balanced parentheses, then strips any clause whose leading keyword is managed by the restore planner:

- `RECOVERY`
- `NORECOVERY`
- `STANDBY`
- `REPLACE`
- `FILE`
- `MOVE`

If no managed clause is present in the input, the original `@OtherRestoreOptions` string is returned verbatim.

## Parameters and defaults

```text
@OtherRestoreOptions nvarchar(max)
```

- `@OtherRestoreOptions`: Optional comma-separated list of native `RESTORE ... WITH` options.

## Results and side effects

Returns `nvarchar(max)` containing the surviving options joined by `', '`, the original string verbatim if nothing was stripped, or `NULL` when the input is `NULL`, whitespace-only, or contains only stripped managed options.

No side effects.

## Transactions, permissions, and limits

- **Read-only scalar function**: Executes no dynamic SQL and does not validate option syntax (native `RESTORE` validates surviving options during execution).
- **Permissions**: Requires `EXECUTE` / `REFERENCES` permission on the function (normally invoked indirectly via `z.usp_RestoreDatabaseGeneratePlan`).

## Example

```sql
select z.fn_FilterRestoreOptions(N'STATS = 10, RECOVERY, REPLACE, MAXTRANSFERSIZE = 4194304');
-- Returns: N'STATS = 10, MAXTRANSFERSIZE = 4194304'
```

## Dependencies

None.
