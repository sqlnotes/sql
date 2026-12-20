# z.fn_GenerateRandomDate

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GenerateRandomDate.sql)

## Purpose and behavior

Maps a caller-supplied random fraction to a `datetime` value within a chosen range, to whole-second precision. Because SQL Server does not permit calling `rand()` directly inside a user-defined function, generate the random fraction in the calling query (for example, using `rand()` or `crypt_gen_random`) and pass it as `@Rand`.

When `@DateFrom` is `NULL`, it defaults to one year before the current local server time (`getdate()`). When `@DateTo` is `NULL`, it defaults to one year after `getdate()`.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Rand` | `float` | Required | Random fraction, typically `0 <= @Rand < 1`. |
| `@DateFrom` | `datetime` | Required (`NULL` allowed) | Range start. `NULL` defaults to `dateadd(year, -1, getdate())`. |
| `@DateTo` | `datetime` | Required (`NULL` allowed) | Range end. `NULL` defaults to `dateadd(year, 1, getdate())`. |

## Results and side effects

Returns `datetime` computed as `dateadd(second, floor(datediff_big(second, @DateFrom, @DateTo) * @Rand), @DateFrom)`.

- `NULL` `@Rand` returns `NULL`.
- The function does not validate that `0 <= @Rand < 1` or that `@DateFrom <= @DateTo`.
- Because `dateadd(second, ...)` takes an `int` offset, ranges whose scaled second offset exceeds signed 32-bit integer limits (about 68 years) raise an arithmetic overflow error.
- No catalog reads or side effects.

## Example

```sql
select z.fn_GenerateRandomDate(rand(checksum(newid())), '2026-01-01', '2026-12-31');
```

## Dependencies

None. Uses built-in `getdate`, `dateadd`, `datediff_big`, and `floor`.
