# z.SeqInt

[System](../readme.md) | [Reference](readme.md) | [Source](../../baseline/1010%20Sequences/z.SeqInt.sql)

## Purpose and behavior

Generates positive `int` identifiers in the current database. Request a value with `next value for z.SeqInt`.

Installation creates the sequence only when `z.SeqInt` does not already exist; re-running baseline scripts preserves the current sequence value.

## Definition

| Property | Value |
| --- | --- |
| Data type | `int` |
| Start value | `1` |
| Increment | `1` |
| Minimum value | `1` |
| Maximum value | `2147483647` |
| Cycle | `no cycle` |
| Cache | SQL Server default |

## Operational limits

Sequence consumption requires appropriate `UPDATE` permission on the sequence and is non-transactional: rolled-back transactions or loss of cached values can leave gaps. Because the sequence uses `no cycle`, requesting a value after `2147483647` has been issued raises an overflow error.

## Example

```sql
select next value for z.SeqInt as NextID;
```

## Dependencies

None.
