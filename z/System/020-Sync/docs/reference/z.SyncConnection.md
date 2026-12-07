# z.SyncConnection

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.SyncConnection.sql)

## Purpose and behavior

Stores reusable connection endpoints referenced as the source or target of a [z.SyncPublication](z.SyncPublication.md). The table supports three endpoint forms:

- **Local current database** (`ConnectionID = 1`, seeded as `local` by [z.usp_DataInitialization_SyncConnection](z.usp_DataInitialization_SyncConnection.md)): both `ConnectionString` and `DatabaseName` are NULL.
- **Same-instance database** (`ConnectionID <> 1`): `DatabaseName` is set and `ConnectionString` is NULL. Supported directly by [z.usp_SyncOne](z.usp_SyncOne.md) and same-instance helper procedures.
- **Remote endpoint** (`ConnectionID <> 1`): `ConnectionString` is set (optionally alongside `DatabaseName`). Reserved for the external Sync application; `z.usp_SyncOne` rejects remote `ConnectionString` endpoints.

Installation creates the table when absent; System post-deployment runs `z.usp_DataInitialization_SyncConnection` to ensure `ConnectionID = 1` (`local`) exists.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| ConnectionID | int | Yes | Explicit connection identifier; primary key. `1` is reserved for the local database |
| Name | nvarchar(128) | Yes | Unique connection name; trimmed and non-empty |
| ConnectionString | nvarchar(max) | No | Remote connection string (for external Sync app); NULL for local and same-instance connections |
| DatabaseName | sysname | No | Database name on the local SQL Server instance (or target database for a remote endpoint); NULL for `ConnectionID = 1` |
| Description | nvarchar(max) | No | Optional application description |
| IsActive | bit | Yes | `1` (`DF_z_SyncConnection_IsActive`); setting to `0` deactivates all publications using this connection |

## Constraints and operational limits

- **Primary key and unique constraint**: `PK_z_SyncConnection` on `(ConnectionID)` and `UQ_z_SyncConnection_Name` on `(Name)`.
- **Check constraints**:
  - `CK_z_SyncConnection_Name`: `datalength(Name) = datalength(trim(Name)) and Name <> ''`.
  - `CK_z_SyncConnection_ConnectionString`: `len(trim(ConnectionString)) > 0` (when non-NULL).
  - `CK_z_SyncConnection_DatabaseName`: `len(trim(DatabaseName)) > 0` (when non-NULL).
  - `CK_z_SyncConnection_Endpoint`: enforces `(ConnectionID = 1 and ConnectionString is null and DatabaseName is null)` or `(ConnectionID <> 1 and (ConnectionString is not null or DatabaseName is not null))`.

`ConnectionID` has no sequence or identity default; callers assign explicit integer IDs for additional connections. Keep credentials out of versioned scripts when populating `ConnectionString`.
