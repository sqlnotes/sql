# z.fn_GetExpectedName

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetExpectedName.sql)

## Purpose and behavior

Builds the conventional object name Schema Z expects for an index or constraint from its parent table, column list, and (for foreign keys) referenced table. Use it when creating objects or auditing existing names against Schema Z naming rules alongside [z.usp_ForceNamingConvention](z.usp_ForceNamingConvention.md) and the catalog views [z.v_Indexes](z.v_Indexes.md), [z.v_ForeignKeys](z.v_ForeignKeys.md), and [z.v_DefaultConstraints](z.v_DefaultConstraints.md).

Accepted `@Type` values and generated naming patterns:

| `@Type` | Generated pattern |
| --- | --- |
| `Index` | `IX_<ParentSchema>_<ParentObject>_<Columns>` |
| `UniqueKey` | `UQ_<ParentSchema>_<ParentObject>_<Columns>` |
| `PrimaryKey` | `PK_<ParentSchema>_<ParentObject>` |
| `NONCLUSTERED COLUMNSTORE` | `IX_NCI_<ParentSchema>_<ParentObject>` |
| `CLUSTERED COLUMNSTORE` | `IX_CCI_<ParentSchema>_<ParentObject>` |
| `ForeignKey` | `FK_<ParentSchema>_<ParentObject>[_<RefSchema>]_<RefObject>_<Columns>` |
| `Default` | `DF_<ParentSchema>_<ParentObject>_<Columns>` |
| `PRIMARY_XML` | `IX_XML_PR_<ParentSchema>_<ParentObject>_<Columns>` |
| `SECONDARY_XML_PATH` | `IX_XML_P_<ParentSchema>_<ParentObject>_<Columns>_PATH` |
| `SECONDARY_XML_VALUE` | `IX_XML_V_<ParentSchema>_<ParentObject>_<Columns>_VALUE` |
| `SECONDARY_XML_PROPERTY` | `IX_XML_R_<ParentSchema>_<ParentObject>_<Columns>_PROPERTY` |

For `ForeignKey`, `_<RefSchema>` is omitted when `@ParentSchemaName = @ReferencedSchemaName`. In `@Columns`, commas and spaces are replaced with underscores (`_`) and square brackets (`[` and `]`) are removed.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Type` | `varchar(50)` | Required | Object kind (see supported values above). Note that `ColumnStore` in the source comment is shorthand and returns `NULL`; pass `NONCLUSTERED COLUMNSTORE` or `CLUSTERED COLUMNSTORE`. |
| `@ParentSchemaName` | `sysname` | Required | Schema name of the parent table. |
| `@ParentObjectName` | `sysname` | Required | Name of the parent table. |
| `@Columns` | `nvarchar(max)` | Required | Comma-separated key or constrained column names (for example, `N'CustomerID,OrderDate'`); ignored for `PrimaryKey` and columnstore types. |
| `@ReferencedSchemaName` | `sysname` | Required (`NULL` allowed when not `ForeignKey`) | Referenced table schema for `ForeignKey`. |
| `@ReferencedObjectName` | `sysname` | Required (`NULL` allowed when not `ForeignKey`) | Referenced table name for `ForeignKey`. |

## Results and side effects

Returns `nvarchar(128)`.

- Unrecognized `@Type` values (or `NULL` required inputs concatenated into the pattern) return `NULL`.
- Names longer than 128 characters are silently truncated to `nvarchar(128)` and can collide with other generated names.
- Pure string helper with no catalog reads or side effects.

## Example

```sql
select	z.fn_GetExpectedName('Index', N'dbo', N'Orders', N'CustomerID,OrderDate', null, null) as IndexName,
		z.fn_GetExpectedName('ForeignKey', N'sales', N'Orders', N'CustomerID', N'dbo', N'Customers') as ForeignKeyName;
-- Returns: IX_dbo_Orders_CustomerID_OrderDate and FK_sales_Orders_dbo_Customers_CustomerID
```

## Dependencies

None. Pure scalar function.
