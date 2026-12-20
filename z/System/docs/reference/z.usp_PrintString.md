# z.usp_PrintString

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_PrintString.sql)

## Purpose and behavior

Prints a long Unicode string (`nvarchar(max)`) to SQL Server's message stream without truncating at SQL Server's 4,000-character `PRINT` limit. Line breaks and empty lines are preserved so generated SQL scripts and diagnostics remain readable.

The procedure splits `@Str` into lines using [z.fn_SplitLines](z.fn_SplitLines.md), splits any line longer than 4,000 characters into fixed-length chunks of at most 4,000 characters using [z.fn_SplitStringFixedLength](z.fn_SplitStringFixedLength.md), and prints each chunk in order (`option(maxrecursion 0)`).

## Parameters and defaults

```text
@Str nvarchar(max)
```

- `@Str`: Unicode text to print.

## Results and side effects

No result set and no data modifications. Writes the text to the client message stream via `PRINT` in chunks of at most 4,000 characters.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on` and opens no transaction.
- **Permissions**: Requires `EXECUTE` on `z.usp_PrintString` and `SELECT` on [z.fn_SplitLines](z.fn_SplitLines.md) and [z.fn_SplitStringFixedLength](z.fn_SplitStringFixedLength.md).

## Example

```sql
declare @Script nvarchar(max) = replicate(cast(N'-- line' + nchar(13) + nchar(10) as nvarchar(max)), 1000);
exec z.usp_PrintString @Str = @Script;
```

## Dependencies

[z.fn_SplitLines](z.fn_SplitLines.md), [z.fn_SplitStringFixedLength](z.fn_SplitStringFixedLength.md).
