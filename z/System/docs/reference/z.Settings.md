# z.Settings

[System](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.Settings.sql)

## Purpose and behavior

Stores database-local configuration settings as named Unicode text values shared among procedures in the current database. Setting names use the database collation and may use dotted groups such as `System.DefaultRetentionDays`. Write values with [z.usp_SetSetting](z.usp_SetSetting.md) and read values with [z.fn_GetSetting](z.fn_GetSetting.md).

Settings affect only code that chooses to read them. No settings are seeded during installation, and no existing System routine automatically reads this table.

The table is installed with System's baseline. When updating an existing database, baseline eligibility determines whether a newly added table script runs; see the [deployment rules](../../../docs/deployment-process.md#baselines-and-identities). Re-running the guarded table script preserves existing rows without altering an existing table definition.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| Name | nvarchar(200) | Yes | Clustered primary key (`PK_z_Settings`); setting name using the database collation |
| Value | nvarchar(max) | Yes | Unicode text value, including empty strings |
| Description | nvarchar(1000) | No | Optional explanation of what the setting controls |

## Constraints and operational limits

- **Primary key**: `PK_z_Settings` clustered on `(Name)`.
- **Text storage**: Values are stored as plain Unicode text; consumers own type conversion and validation. Missing settings and empty-string values (`N''`) are distinct.
- **No secret protection**: The table does not provide encrypted secret storage.

## Dependencies

None. Read by [z.fn_GetSetting](z.fn_GetSetting.md) and maintained by [z.usp_SetSetting](z.usp_SetSetting.md).
