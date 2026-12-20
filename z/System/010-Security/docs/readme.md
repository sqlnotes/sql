# Security

[System documentation](../../docs/readme.md)

Security provides script-generation helpers for logins and permissions, direct-execution procedures for copying database principals and permissions (with plan-preview support), and repair procedures for orphaned users, remapped logins, and user-defined server-role ownership.

- [Usage and examples](usage.md)
- [Architecture and limitations](architecture.md)
- [Object reference](reference/readme.md)

## Operational scope

Functions (`z.fn_BuildQueryCopy*`) return executable SQL text without applying changes. Review generated text before execution and treat login output as sensitive security material because it can contain password hashes and SIDs. Direct-execution procedures apply changes immediately using the caller's SQL Server permissions; `z.usp_CopyDatabasePrincipal`, `z.usp_CopyObjectPermission`, and `z.usp_CopyUserPermission` also support `@ShowPlan` preview modes.

## Prerequisites

Server and database security catalogs provide metadata; native `CREATE LOGIN`, `CREATE USER`, `CREATE ROLE`, `GRANT`/`DENY`/`REVOKE`, `ALTER USER`, `ALTER ROLE`, and `ALTER AUTHORIZATION` statements provide execution. There are no cross-feature dependencies.

## Version constraint

`z.fn_BuildQueryCopyUserPermission` and `z.usp_CopyUserPermission` reference `sys.external_languages` (`external_language_id`, `language`), available from the minimum supported SQL Server version, 2019 (15.x).
