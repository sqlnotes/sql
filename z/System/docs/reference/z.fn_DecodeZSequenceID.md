# z.fn_DecodeZSequenceID

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_DecodeZSequenceID.sql)

## Purpose and behavior

Splits a Schema Z `bigint` identifier created by [z.fn_GenerateZSequenceID](z.fn_GenerateZSequenceID.md) into its embedded timestamp and 28-bit sequence number. Use [z.fn_ZSequenceIDToDatetime](z.fn_ZSequenceIDToDatetime.md) when you only need the timestamp as a scalar value.

The function divides `@SequenceID` by `268435456` (2^28) to recover elapsed seconds since `1900-01-01` and uses `@SequenceID % 268435456` for the sequence component. It decodes any supplied `bigint` value without verifying that it was originally generated as a Schema Z identifier.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@SequenceID` | `bigint` | Required | Schema Z `bigint` identifier to decode. |

## Results and side effects

Inline table-valued function returning one row:

| Column | Type | Description |
| --- | --- | --- |
| `Date` | `datetime` | Timestamp decoded from the upper bits (seconds since `1900-01-01`). |
| `Sequence` | `bigint` | Sequence value decoded from the lower 28 bits (`@SequenceID % 268435456`). |

- `NULL` input returns one row with `NULL` in both columns.
- Extreme `bigint` values whose decoded timestamp falls outside SQL Server `datetime` range (`1753-01-01` through `9999-12-31`) raise a `datetime` overflow error.
- Pure calculation with no catalog reads or side effects.

## Example

```sql
declare @ID bigint = z.fn_GenerateZSequenceID('2026-01-15 12:30:00', 42);

select Date, Sequence
from z.fn_DecodeZSequenceID(@ID);
-- Returns: Date = 2026-01-15 12:30:00.000, Sequence = 42
```

## Dependencies

None. Related helpers: [z.fn_GenerateZSequenceID](z.fn_GenerateZSequenceID.md), [z.fn_ZSequenceIDToDatetime](z.fn_ZSequenceIDToDatetime.md), and [z.SeqGeneralID](z.SeqGeneralID.md).
