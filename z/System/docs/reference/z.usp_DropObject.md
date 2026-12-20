# z.usp_DropObject

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_DropObject.sql)

## Purpose and behavior

Drops a supported database object in the current database by name. Use it in cleanup or deployment scripts that need a single entry point for different kinds of objects without branching on object type.

The procedure resolves `@ObjectName` via `object_id(@ObjectName)` against `sys.objects` in the current database and executes the matching `DROP` (or `ALTER TABLE ... DROP CONSTRAINT`) statement.

Supported `sys.objects.type_desc` values:

- Tables, views, sequences, synonyms, rules, and queues: `USER_TABLE`, `VIEW`, `SEQUENCE_OBJECT`, `SYNONYM`, `RULE`, `SERVICE_QUEUE`
- Procedures, functions, aggregates, and triggers: `SQL_STORED_PROCEDURE`, `CLR_STORED_PROCEDURE`, `EXTENDED_STORED_PROCEDURE`, `REPLICATION_FILTER_PROCEDURE`, `SQL_SCALAR_FUNCTION`, `SQL_INLINE_TABLE_VALUED_FUNCTION`, `SQL_TABLE_VALUED_FUNCTION`, `CLR_SCALAR_FUNCTION`, `CLR_TABLE_VALUED_FUNCTION`, `AGGREGATE_FUNCTION`, `SQL_TRIGGER`, `CLR_TRIGGER`
- Table constraints: `PRIMARY_KEY_CONSTRAINT`, `UNIQUE_CONSTRAINT`, `FOREIGN_KEY_CONSTRAINT`, `CHECK_CONSTRAINT`, `DEFAULT_CONSTRAINT`, `EDGE_CONSTRAINT`

## Parameters and defaults

```text
@ObjectName nvarchar(512) = null
```

- `@ObjectName`: Name of the object in the current database (optionally schema-qualified). `null` or an unresolved/unsupported object name produces no command and succeeds as a no-op.

## Results and side effects

No result set. Drops the resolved object in the current database, or does nothing if `@ObjectName` is `null`, does not exist, or has an unsupported type.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on` and opens no explicit transaction.
- **Dependencies**: Dependent objects (such as foreign keys referencing a table or schema-bound views) are not removed automatically; SQL Server raises the standard DDL error if dependencies block the drop.
- **Permissions**: The caller needs the relevant DDL permission (`ALTER` or `CONTROL`) to drop the target object.

## Example

```sql
exec z.usp_DropObject @ObjectName = N'dbo.vw_LegacyReport';
exec z.usp_DropObject @ObjectName = N'dbo.DF_Orders_CreatedDate';
```

## Dependencies

`sys.objects`, `sys.schemas`.
