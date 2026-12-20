# z.fn_IsLinux

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_IsLinux.sql)

## Purpose and behavior

Checks whether the SQL Server host operating system is Linux by testing whether `lower(@@version)` contains `'linux'`.

## Parameters and defaults

This function takes no parameters.

## Results and side effects

Returns `bit`: `1` when `@@version` indicates a Linux host, otherwise `0`.

- String matching follows the current database collation.
- No catalog reads or side effects.

## Example

```sql
select z.fn_IsLinux() as IsLinux;
```

## Dependencies

None. Uses built-in `@@version`.
