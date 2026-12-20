# z.fn_GetLastCommittedRowVersion

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetLastCommittedRowVersion.sql)

## Purpose and behavior

Returns an inclusive upper `rowversion` watermark for incremental polling of changes in the current database: one less than `min_active_rowversion()`. Capture the watermark before reading changed rows so values belonging to uncommitted transactions are deferred until a later poll.

When no active transactions hold rowversions, `min_active_rowversion()` returns `@@dbts + 1`, so this function returns `@@dbts`. When older transactions are still active, later committed rowversions can lie above the watermark and are deferred to a subsequent poll rather than skipped.

## Parameters and defaults

This function takes no parameters.

## Results and side effects

Returns `binary(8)` representing the inclusive upper `rowversion` watermark.

- Read changed rows with `RowVersion > @PreviousWatermark and RowVersion <= @CurrentWatermark`, then persist `@CurrentWatermark` as the next poll's `@PreviousWatermark`.
- Handles the unsigned-to-signed boundary at `0x8000000000000000` by returning `0x7FFFFFFFFFFFFFFF` instead of overflowing `bigint` subtraction.
- No table writes or side effects.

## Transactions, permissions, and limits

- The returned value need not match an existing or committed row because rolled-back changes also consume `rowversion` values.
- The watermark does not establish snapshot visibility on its own.
- Assumes a nonzero database `rowversion` counter (`0x0000000000000000` has no unsigned predecessor).

## Example

```sql
declare @PreviousWatermark binary(8) = 0x0000000000000000;
declare @CurrentWatermark binary(8) = z.fn_GetLastCommittedRowVersion();

select *
from dbo.Orders
where RowVer > @PreviousWatermark
	and RowVer <= @CurrentWatermark;
```

## Dependencies

None. Uses built-in `min_active_rowversion()`.
