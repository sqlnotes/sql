# Security architecture

[Subsystem](readme.md) | [Object index](reference/readme.md)

The module has two kinds of tools: functions that produce security scripts for review, and procedures that change existing user mappings or role ownership. Generating a script does not apply it. Direct-change procedures require the caller's normal SQL Server administration permissions.

## Dependencies and installation

Server and database security catalogs provide input; native `create login`, `grant`/`deny`/`revoke`, `alter user`, and `alter authorization` provide execution. There are no cross-feature dependencies.

## Data and control flow

The three `z.fn_BuildQueryCopy*` functions read security catalogs and return executable SQL text without executing it:
- `z.fn_BuildQueryCopyLogin` scripts SQL logins (with hashed passwords and SIDs), Windows logins/groups, and user-defined server roles.
- `z.fn_BuildQueryCopyLoginPermission` scripts server-level permissions and server-role memberships (`sys.server_role_members`), substituting `@TargetLogin` when provided.
- `z.fn_BuildQueryCopyUserPermission` scripts database-level permissions and database-role memberships (`sys.database_role_members`), substituting `@TargetUser` when provided.

`z.usp_CopyObjectPermission` copies object/column permissions and optionally explicit ownership between schema-scoped objects in the current or specified `@DatabaseName` using additive merge (`@ReplaceExisting = 0`) or exact replace (`@ReplaceExisting = 1`) semantics. `z.usp_CopyUserPermission` copies database-scoped permissions and optionally database role memberships between database users and user-defined roles in `@DatabaseName` using the same additive/replace model, with `@ShowPlan = 1` supporting both same-database previews and standalone script generation for other databases. `z.usp_FixOrphanUser` and `z.usp_RemapUserToLogin` directly update current-database user-to-login mappings. `z.usp_ChangeServerRoleOwnerToSA` transfers ownership of user-defined server roles to `sa`.

## Version constraint

`z.fn_BuildQueryCopyUserPermission` and `z.usp_CopyUserPermission` reference `sys.external_languages`, available starting in SQL Server 2019 (15.x).
