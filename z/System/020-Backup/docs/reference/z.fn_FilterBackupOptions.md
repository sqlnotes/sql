# z.fn_FilterBackupOptions

[Backup](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_FilterBackupOptions.sql)

## Purpose and behavior

Scalar helper function used by [z.usp_BackupDatabase](z.usp_BackupDatabase.md) to sanitize `@OtherBackupOptions` before appending them to a native `BACKUP ... WITH` clause.

It scans the input using collation-independent UTF-16 offsets, removes line (`--`) and nested block (`/* ... */`) SQL comments, and strips the top-level clauses managed directly by `z.usp_BackupDatabase`:

- `COMPRESSION` (including parenthesized arguments such as `COMPRESSION (ALGORITHM = ZSTD)`)
- `NO_COMPRESSION`
- `DIFFERENTIAL`
- `COPY_ONLY`

Quoted literals (`'...'`), double-quoted strings (`"..."`), bracketed identifiers (`[...]`), and parenthesized sub-expressions are preserved intact. Remaining clauses are returned in input order, including duplicates. Malformed switch clauses (such as unbalanced parentheses, unclosed quotes/comments, or unexpected trailing tokens on managed switches) are left in the output so native `BACKUP` rejects them explicitly.

## Parameters and defaults

```text
@OtherBackupOptions nvarchar(max)
```

- `@OtherBackupOptions`: Optional comma-separated list of native `BACKUP ... WITH` options.

## Results and side effects

Returns `nvarchar(max)` containing the surviving comma-separated options, or `NULL` when the input is `NULL`, whitespace-only, comment-only, or contains only managed options.

If the input contains a comma separator but every surviving clause is empty (an invalid comma list), returns `N','` so native `BACKUP` reports a syntax error rather than silently ignoring the invalid separator.

No side effects.

## Transactions, permissions, and limits

- **Read-only scalar function**: Deterministic for a given input; executes no dynamic SQL and does not validate option names against SQL Server syntax (native `BACKUP` performs final validation).
- **Permissions**: Requires `EXECUTE` / `REFERENCES` permission on the function (normally invoked indirectly via `z.usp_BackupDatabase`).

## Example

```sql
select z.fn_FilterBackupOptions(N'COMPRESSION, STATS = 5, CHECKSUM, COPY_ONLY');
-- Returns: N' STATS = 5, CHECKSUM'
```

## Dependencies

None.
