# z.SeqGeneralID

[System](../readme.md) | [Reference](readme.md) | [Source](../../baseline/1010%20Sequences/z.SeqGeneralID.sql)

## Purpose and behavior

Supplies the sequence component of a Schema Z datetime-encoded `bigint` identifier. Request a value with `next value for z.SeqGeneralID`, then pass it with a datetime to [z.fn_GenerateZSequenceID](z.fn_GenerateZSequenceID.md), where seconds since 1900 form the higher bits and the sequence supplies the low 28 bits. Use [z.fn_DecodeZSequenceID](z.fn_DecodeZSequenceID.md) to extract the datetime and sequence components.

Installation creates the sequence only when `z.SeqGeneralID` does not already exist; re-running baseline scripts preserves the current sequence value.

## Definition

| Property | Value |
| --- | --- |
| Data type | `int` |
| Start value | `1` |
| Increment | `1` |
| Minimum value | `1` |
| Maximum value | `268435455` |
| Cycle | `cycle` |
| Cache | `268435455` |

## Operational limits

Sequence consumption requires appropriate `UPDATE` permission on the sequence and is non-transactional: rolled-back transactions, restarts, or cache loss can leave gaps. Because the sequence uses `cycle`, values wrap back to `1` after `268435455`, so reuse is possible when more than 268,435,455 values are generated within the same second.

## Example

```sql
declare @Seq int = next value for z.SeqGeneralID;
select z.fn_GenerateZSequenceID(sysdatetime(), @Seq) as GeneratedID;
```

## Dependencies

None. Used with [z.fn_GenerateZSequenceID](z.fn_GenerateZSequenceID.md) and [z.fn_DecodeZSequenceID](z.fn_DecodeZSequenceID.md).
