# z.usp_ExecuteProcedures

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_ExecuteProcedures.sql)

## Purpose and behavior

Runs groups of maintenance or initialization procedures across selected databases on the current SQL Server instance. Each matched procedure runs in its own database with no arguments.

Each filter parameter accepts comma-separated SQL `LIKE` patterns:

- A comma (`,`) always separates list entries. Spaces around list entries and empty entries are ignored.
- `%` matches any sequence of characters, `_` matches any single character, and `!` is the escape character (use `!_` for a literal underscore, `!%` for a literal percent, `!!` for a literal exclamation mark, and `![` for a literal left bracket).
- An object must match at least one inclusion pattern and fail every exclusion pattern. Overlapping patterns select the same procedure only once.
- Procedure patterns apply to the unqualified procedure name in every selected schema.
- Database patterns are evaluated under the dispatcher database's collation; schema and procedure patterns are evaluated under each target database's catalog collation (`catalog_default`).

| Scope | Inclusion | Exclusion |
| --- | --- | --- |
| Database | `@DatabaseNames = null` selects the database where `z.usp_ExecuteProcedures` is installed. `%` selects all visible, accessible, online databases (`state = 0` and `has_dbaccess(name) = 1`). | `@ExcludedDatabaseNames` can exclude the current database too. Use `master, model, msdb, tempdb` with `%` to omit the four system databases. |
| Schema | `@SchemaNames` defaults to `N'%'`, which includes all schemas. `null` also includes all schemas. | `@ExcludedSchemaNames` removes matching schemas from each selected database. |
| Procedure | Supply `@ProcedureNames` explicitly. `%` includes all matching visible procedures. | `@ExcludedProcedureNames` removes matching procedure names in every selected schema. |

`z.usp_ExecuteProcedures` itself is always excluded. A scan with no matching procedures succeeds as a no-op.

**Discovery and execution order**: The dispatcher builds the full procedure list across all selected databases before executing any procedure, sorts the list by `(DatabaseName, SchemaName, ProcedureName)` using the dispatcher database's collation, and executes each entry by its three-part name. Procedures created after discovery are picked up on a subsequent call. If a listed procedure is dropped after discovery and before execution, it is skipped without error.

**Concurrency and semaphores**: Executors in the same dispatcher database share one single-slot `Session`-scoped semaphore per target procedure (`z.ExecuteProcedures:<ObjectID>` for local procedures, or `z.ExecuteProcedures:<DatabaseName>:<ObjectID>` for cross-database procedures) via [z.usp_AcquireSemaphore](z.usp_AcquireSemaphore.md) with `@LockTimeout = 0`. A busy procedure is skipped immediately without waiting. Because each executor holds its own discovered list, an executor can run a procedure again after another executor releases its slot. For example, if thread 1 starts procedure 1 while thread 2 skips procedure 1 and finishes procedure 2, thread 1 will reach procedure 2 later and run it a second time. Use a single executor when each matching procedure must run once per call and remain installed; multiple executors are suitable when repeated execution is acceptable or when each procedure drops itself before releasing its slot. Dispatchers installed in different databases use independent semaphores.

## Parameters and defaults

```text
@SchemaNames nvarchar(max) = N'%'
@ProcedureNames nvarchar(max)
@ExcludedProcedureNames nvarchar(max) = null
@DatabaseNames nvarchar(max) = null
@ExcludedDatabaseNames nvarchar(max) = null
@ExcludedSchemaNames nvarchar(max) = null
```

- `@SchemaNames`: Comma-separated `LIKE` patterns for schemas to include. Defaults to `N'%'`; `null` also includes all schemas.
- `@ProcedureNames`: Required comma-separated `LIKE` patterns for unqualified procedure names to include.
- `@ExcludedProcedureNames`: Optional comma-separated `LIKE` patterns for procedure names to exclude.
- `@DatabaseNames`: Optional comma-separated `LIKE` patterns for databases to include. `null` (default) targets only the dispatcher's current database.
- `@ExcludedDatabaseNames`: Optional comma-separated `LIKE` patterns for databases to exclude.
- `@ExcludedSchemaNames`: Optional comma-separated `LIKE` patterns for schemas to exclude.

When updating legacy callers, rename `@SchemaName` to `@SchemaNames` and `@NamePattern` to `@ProcedureNames`, and escape any literal wildcard characters in schema and exclusion names.

## Results and side effects

No result set of its own; any result sets come from the individual executed procedures and can have different shapes.

- **Discovery errors**: If discovery fails, the dispatcher rethrows the error and ends the call before executing any procedure.
- **Execution errors**: If a selected procedure raises a catchable error, the dispatcher rolls back any open transaction (`if @@trancount > 0 rollback`), releases the semaphore slot, records the formatted error via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md), and continues to the next procedure. Collected execution errors are printed in 2,000-character chunks after the scan finishes.
- **Return codes**: The dispatcher makes one attempt per selected procedure and ignores procedure return codes.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount, xact_abort on` and `cursor_close_on_commit off`. Call from a connection without an enclosing transaction; called procedures manage their own transactions, and an error in a called procedure executes `rollback` if `@@trancount > 0`.
- **Target procedure signature**: Selected procedures are invoked with no arguments, so any parameters they declare must have defaults.
- **Compatibility level**: Schema Z must be installed in the dispatcher database, which requires compatibility level `130` or later for `string_split`. Target databases do not need Schema Z installed and may use older compatibility levels.
- **Permissions**: The caller needs access to each selected target database (`has_dbaccess`), metadata visibility on `sys.procedures` and `sys.schemas`, and `EXECUTE` permission on the selected procedures, [z.usp_AcquireSemaphore](z.usp_AcquireSemaphore.md), [z.usp_ReleaseSemaphore](z.usp_ReleaseSemaphore.md), and [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).

## Example

```sql
-- Run refresh procedures in dbo and reporting across matching databases,
-- skipping staging databases and procedures ending in _Preview.
exec z.usp_ExecuteProcedures
	@DatabaseNames = N'Sales!_%, Reporting',
	@ExcludedDatabaseNames = N'%!_Stage',
	@SchemaNames = N'dbo, reporting',
	@ProcedureNames = N'usp!_Refresh!_%, usp!_RebuildCache',
	@ExcludedProcedureNames = N'%!_Preview';
```

## Dependencies

[z.usp_AcquireSemaphore](z.usp_AcquireSemaphore.md), [z.usp_ReleaseSemaphore](z.usp_ReleaseSemaphore.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md), `sys.databases`, `sys.procedures`, `sys.schemas`, `sys.sp_executesql`, `string_split`.
