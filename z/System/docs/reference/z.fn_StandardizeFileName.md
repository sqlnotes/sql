# z.fn_StandardizeFileName

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_StandardizeFileName.sql)

## Purpose and behavior

Sanitizes a string so it is safe to use as a filename component. Backup, restore, and cleanup routines share this transformation so they agree on generated file names.

- Replaces filename-unsafe characters (`<>:"/\|?*`), spaces, and ASCII control characters `0x01`–`0x1F` with underscores (`_`) using `Latin1_General_100_BIN2`.
- Replaces a trailing period (`.`) with an underscore (`_`).
- Preserves Unicode characters and original casing.

This is purely a filename-component transformation; it does not rename SQL Server databases or logical files, nor does it validate filesystem paths or directory access.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@FileName` | `nvarchar(max)` | Required | Raw name or filename component to sanitize. |

## Results and side effects

Returns `nvarchar(max)` with unsafe characters replaced by underscores, or `NULL` when `@FileName` is `NULL`.

- No catalog reads, filesystem calls, or side effects.

## Example

```sql
select	z.fn_StandardizeFileName(N'Sales / West') as SafeName,
		z.fn_StandardizeFileName(N'Archive.') as NoTrailingDot;
-- Returns: N'Sales___West' and N'Archive_'
```

## Dependencies

None. Pure scalar function using built-in `translate` and `replicate`.
