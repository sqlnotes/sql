# z.usp_RemoveSchemaZ

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_RemoveSchemaZ.sql)

## Purpose and behavior

Uninstalls Schema Z from the current database by removing Schema Z plan guides, schema-`z` objects, user-defined types, XML schema collections, shared AsyncChannel Service Broker definitions, generic partition schemes and functions, `z.usp_RemoveSchemaZ` itself, and finally schema `z`.

This is a destructive operation. Review external dependencies and operational limits in [architecture and operational limits](../architecture.md#operational-limits-and-troubleshooting) before confirming.

Removal sequence:

1. Drops plan guides scoped to objects in schema `z` (`sys.plan_guides`).
2. Iteratively drops schema-`z` objects (excluding `z.usp_RemoveSchemaZ`) from deepest child level upward, prioritizing foreign keys, edge constraints, triggers, check/default/unique/primary-key constraints, and dropping associated Service Broker services before dropping `SERVICE_QUEUE` objects. Objects whose drop fails are temporarily skipped and retried on subsequent passes as long as at least one object was dropped in the pass.
3. Drops user-defined types and XML schema collections in schema `z`.
4. Drops the shared AsyncChannel Broker contract (`/SchemaZ/AsyncChannel/Contract`) and message type (`/SchemaZ/AsyncChannel/Message`) if present.
5. Drops the generic partition schemes and functions (`PS_SchemaZPartitionGenericDateTime`, `PF_SchemaZPartitionGenericDateTime`, `PS_SchemaZPartitionGeneric`, `PF_SchemaZPartitionGeneric`) if present.
6. Drops `z.usp_RemoveSchemaZ` itself and drops schema `z`.

## Parameters and defaults

```text
@Confirm bit = 0
```

- `@Confirm`: Safety guard. Must be `1` to proceed; `0` (default) or `null` throws error `50000` (`Please confirm removing z schema by passing value 1`).

## Results and side effects

No result set. Prints `error_message()` for any individual object drop that fails during a retry pass. Permanently removes Schema Z objects and data from the current database.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on` and opens no explicit transaction. Drops take effect immediately and cannot be rolled back as a single unit.
- **External references**: Objects referenced by schemas outside `z` (for example, foreign keys, schema-bound views, or tables using the generic partition schemes) can block removal of individual objects and ultimately prevent `drop schema z` from succeeding.
- **External artifacts not removed**: SQL Agent jobs, server-level settings, and objects outside the current database are not removed automatically.
- **Permissions**: Requires broad database DDL permissions (such as `db_owner` or equivalent `CONTROL`/`ALTER` permissions across schema `z`, plan guides, Service Broker contracts/message types, and partition schemes/functions).

## Example

```sql
exec z.usp_RemoveSchemaZ @Confirm = 1;
```

## Dependencies

`sys.plan_guides`, `sys.objects`, `sys.schemas`, `sys.services`, `sys.types`, `sys.xml_schema_collections`, `sys.service_contracts`, `sys.service_message_types`, `sys.partition_schemes`, `sys.partition_functions`, `sys.sp_control_plan_guide`.
