# z.usp_DataInitializationMaster

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_DataInitializationMaster.sql)

## Purpose and behavior

Runs the current database's data-initialization procedures sequentially through [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md). Use it to populate or reconcile reference data during setup or deployment.

It selects procedures whose names start with `usp_DataInitialization` (excluding `usp_DataInitializationHelper` and `usp_DataInitializationMaster`) in schema and procedure name order. By default, it runs procedures in schema `z`; pass `@SchemaName = null` to include all schemas in the current database.

Any SQL `LIKE` wildcard characters (`!`, `[`, `%`, `_`) and spaces in `@SchemaName` are escaped before forwarding to [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md), so `@SchemaName` always matches a single literal schema name.

## Parameters and defaults

```text
@SchemaName nvarchar(128) = 'z'
```

- `@SchemaName`: Single schema name to scan (defaults to `'z'`), or `null` to include all schemas. Must not contain a comma (`,`), or the procedure throws error `50000`.

## Results and side effects

No direct result set (any result sets come from the individual initialization procedures). Executes each matching `usp_DataInitialization*` procedure with no arguments.

If a matching procedure raises a catchable error, [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md) rolls back any open transaction, releases its semaphore slot, continues with the remaining procedures, and prints the collected errors after the scan. A discovery error (or a comma in `@SchemaName`) terminates the call before any initialization procedure runs.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount, xact_abort on`. Call from a session without an enclosing transaction; each initialization procedure manages its own transactions.
- **Concurrency**: Run a single initializer when each procedure must execute at most once per call. Because [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md) builds a list per caller and skips only currently busy procedures, concurrent calls can execute an initialization procedure more than once.
- **Permissions**: Requires `EXECUTE` on `z.usp_DataInitializationMaster`, [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md), and the matching initialization procedures, plus whatever permissions each initializer requires.

## Example

```sql
-- Run all schema-z data-initialization procedures
exec z.usp_DataInitializationMaster;

-- Run data-initialization procedures across all schemas
exec z.usp_DataInitializationMaster @SchemaName = null;
```

## Dependencies

[z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md).
