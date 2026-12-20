# z.fn_GenerateZSequenceID

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GenerateZSequenceID.sql)

## Purpose and behavior

Creates a time-ordered `bigint` identifier by combining elapsed seconds since `1900-01-01` in the upper bits with a 28-bit sequence number in the lower bits:

```text
datediff_big(second, '1900-01-01', isnull(@Date, getutcdate())) * 268435456 | @SeqGeneralID
```

It is designed to pair with [z.SeqGeneralID](z.SeqGeneralID.md). Use [z.fn_DecodeZSequenceID](z.fn_DecodeZSequenceID.md) to recover both components or [z.fn_ZSequenceIDToDatetime](z.fn_ZSequenceIDToDatetime.md) to read only the timestamp.

System post-deployment removes the former `z.fn_GetZSequenceID` in [DeprecatedObject.sql](../../post/DeprecatedObject.sql). Replace calls to `z.fn_GetZSequenceID(@Sequence)` with `z.fn_GenerateZSequenceID(null, @Sequence)` before deploying, including application queries and external database objects; schema-bound dependencies can prevent removal.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Date` | `datetime` | Required (`NULL` allowed) | Timestamp to encode (to the second). When `NULL`, uses `getutcdate()`. |
| `@SeqGeneralID` | `bigint` | Required | Sequence value to place in the lower 28 bits (`0` to `268435455`). |

## Results and side effects

Returns `bigint`, or `NULL` when `@SeqGeneralID` is `NULL`.

- The function does not allocate sequence values or enforce uniqueness: calling it twice with the same second and sequence number produces the same identifier.
- Supply a `@SeqGeneralID` value that fits in 28 bits; values outside `0`–`268435455` bleed into the timestamp bits through bitwise OR.
- Pure calculation with no catalog reads or side effects.

## Example

```sql
declare @Seq bigint = next value for z.SeqGeneralID;
declare @ID bigint = z.fn_GenerateZSequenceID(null, @Seq);

select @ID as SequenceID;

select Date, Sequence
from z.fn_DecodeZSequenceID(@ID);
```

## Dependencies

None. Designed to work with [z.SeqGeneralID](z.SeqGeneralID.md), [z.fn_DecodeZSequenceID](z.fn_DecodeZSequenceID.md), and [z.fn_ZSequenceIDToDatetime](z.fn_ZSequenceIDToDatetime.md).
