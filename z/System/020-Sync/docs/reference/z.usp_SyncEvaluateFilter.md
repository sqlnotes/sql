# z.usp_SyncEvaluateFilter

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncEvaluateFilter.sql)

## Purpose and behavior

Evaluates the `z.SyncFilter` script assigned to an active sync configuration against its local source database and returns the computed window or watermark parameters (`@Param1` through `@Param6`) and `@IsInitializationCompleted`. `z.usp_SyncOne` calls this procedure before deciding whether to deploy target objects and run the initialization or incremental source query.

Before executing the filter script, the procedure loads `Param1` and `Param2` from `z.SyncConfig` and the last persisted `Param3`–`Param6` and `IsInitializationCompleted` (defaulting to `0` when no progress row exists) from `z.SyncProgress`. The filter script then runs in the source database via `<SourceDatabase>.sys.sp_executesql` and updates those output parameters.

## Parameters and defaults

```text
@ConfigID int
@Param1 sql_variant = null output
@Param2 sql_variant = null output
@Param3 sql_variant = null output
@Param4 sql_variant = null output
@Param5 sql_variant = null output
@Param6 sql_variant = null output
@IsInitializationCompleted bit = null output
@EvaluateAsDelta bit = 0
```

- `@ConfigID`: Active configuration ID in `z.SyncConfig`.
- `@Param1`–`@Param6` and `@IsInitializationCompleted`: Output parameters populated from config/progress metadata and then updated by the filter script. Any caller-supplied input values are overwritten before the filter script runs.
- `@EvaluateAsDelta`: When `1` and `z.SyncProgress.Param4` is non-null, evaluates the filter script with `@IsInitializationCompleted = 1` so incremental delta ranges can be computed while initialization is still incomplete (used by interleaved delta passes during initialization).

## Results and side effects

No result set and no writes to `z.SyncProgress` (checkpoint persistence is handled separately by `z.usp_UpdateSyncProgress`). Returns the evaluated `@Param1`–`@Param6` and `@IsInitializationCompleted` values via output parameters.

Throws error `50000` when:
- No active combination of `z.SyncConfig`, `z.SyncPublication`, `z.SyncConnection` (source), and `z.SyncFilter` exists for `@ConfigID`.
- The source connection has a non-null `ConnectionString` (remote source filters must be evaluated by the Sync application).

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no explicit transaction. Supports only local same-instance source databases (`ConnectionString is null`).

Requires `SELECT` on `z.SyncConfig`, `z.SyncFilter`, `z.SyncPublication`, `z.SyncConnection`, and `z.SyncProgress`, plus whatever source-database permissions the assigned filter script requires (for example, `SELECT` on the source table, Change Tracking functions, or `cdc.change_tables`).

## Example

```sql
declare	@Param1 sql_variant, @Param2 sql_variant,
		@Param3 sql_variant, @Param4 sql_variant,
		@Param5 sql_variant, @Param6 sql_variant,
		@IsInitializationCompleted bit;

exec z.usp_SyncEvaluateFilter
	@ConfigID = 10,
	@Param1 = @Param1 output, @Param2 = @Param2 output,
	@Param3 = @Param3 output, @Param4 = @Param4 output,
	@Param5 = @Param5 output, @Param6 = @Param6 output,
	@IsInitializationCompleted = @IsInitializationCompleted output;
```

## Dependencies

`z.SyncConfig`, `z.SyncFilter`, `z.SyncPublication`, `z.SyncConnection`, `z.SyncProgress`.
