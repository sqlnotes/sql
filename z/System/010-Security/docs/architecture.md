# Security architecture

[Security](readme.md) | [Usage](usage.md) | [Object reference](reference/readme.md)

The Security subsystem separates read-only script generation from direct-execution administration procedures. Script-generation functions inspect SQL Server catalogs and return SQL text for review without modifying state; direct-execution procedures apply principal copies, permission synchronizations, login remappings, or role-ownership changes using the caller's native SQL Server permissions.

## Execution model

```mermaid
flowchart TD
    Caller["Caller / Administrator"]

    subgraph ScriptGen["Script-Generation Helpers (Read-Only)"]
        F1["z.fn_BuildQueryCopyLogin"]
        F2["z.fn_BuildQueryCopyLoginPermission"]
        F3["z.fn_BuildQueryCopyUserPermission"]
        SqlOut["Returned SQL Text (Review Before Executing)"]
    end

    subgraph DirectCopy["Permission and Principal Copy Procedures"]
        P1["z.usp_CopyDatabasePrincipal"]
        P2["z.usp_CopyObjectPermission"]
        P3["z.usp_CopyUserPermission"]
        PlanOut["Plan Preview (@ShowPlan = 1 or 2)"]
        ApplyCopy["Direct Execution (@ShowPlan = 0)"]
    end

    subgraph DirectRepair["Login and Orphan-User Repair Procedures"]
        R1["z.usp_FixOrphanUser"]
        R2["z.usp_RemapUserToLogin"]
        R3["z.usp_ChangeServerRoleOwnerToSA"]
        ApplyRepair["Direct ALTER USER / ALTER AUTHORIZATION"]
    end

    Catalogs[("SQL Server Security Catalogs")]

    Caller --> F1 & F2 & F3
    F1 & F2 & F3 --> Catalogs
    F1 & F2 & F3 --> SqlOut

    Caller --> P1 & P2 & P3
    P1 & P2 & P3 --> Catalogs
    P1 & P2 & P3 --> PlanOut
    P1 & P2 & P3 --> ApplyCopy

    Caller --> R1 & R2 & R3
    R1 & R2 & R3 --> Catalogs
    R1 & R2 & R3 --> ApplyRepair
```

## Dependencies and installation

Server and database security catalogs provide input; native `CREATE LOGIN`, `CREATE USER`, `CREATE ROLE`, `GRANT`/`DENY`/`REVOKE`, `ALTER USER`, `ALTER ROLE`, and `ALTER AUTHORIZATION` provide execution. There are no cross-feature dependencies.

## Data and control flow

### Script-generation functions

The three `z.fn_BuildQueryCopy*` functions read security catalogs and return executable SQL text without executing it:

- `z.fn_BuildQueryCopyLogin` scripts SQL logins (with hashed passwords and SIDs), Windows logins/groups, and user-defined server roles.
- `z.fn_BuildQueryCopyLoginPermission` scripts server-level permissions and server-role memberships (`sys.server_role_members`), substituting `@TargetLogin` when provided.
- `z.fn_BuildQueryCopyUserPermission` scripts database-level permissions and database-role memberships (`sys.database_role_members`), substituting `@TargetUser` when provided.

### Permission and principal copy procedures

- `z.usp_CopyDatabasePrincipal` scripts or copies user-defined database roles, supported database users, role memberships, and explicit non-`dbo` role/schema ownership from `@SourceDatabaseName` to `@TargetDatabaseName` on the same instance, supporting `@ShowPlan` preview modes (`1` and `2`) and `@PlanJson` output.
- `z.usp_CopyObjectPermission` copies object and column permissions and optionally explicit ownership between schema-scoped objects in the current or specified `@DatabaseName` (or across same-instance databases via `@TargetDatabaseName`) using additive merge (`@ReplaceExisting = 0`) or exact replace (`@ReplaceExisting = 1`) semantics.
- `z.usp_CopyUserPermission` copies database-scoped permissions, optional database role memberships, and optional explicit ownership between database users and user-defined roles using the same additive/replace model, with `@ShowPlan = 1` supporting both same-database previews and standalone script generation for other databases.

### Login and orphan-user repair procedures

- `z.usp_FixOrphanUser` and `z.usp_RemapUserToLogin` directly update current-database user-to-login mappings via `ALTER USER`.
- `z.usp_ChangeServerRoleOwnerToSA` transfers ownership of user-defined server roles to `sa` via `ALTER AUTHORIZATION`.

## Operational limits and troubleshooting

If a generated script is empty, verify the source principal name and your catalog metadata visibility. If a mapping, copy, or ownership change fails, verify that the destination login or principal exists and that you hold permission to alter the selected principals. Direct repair procedures (`z.usp_FixOrphanUser`, `z.usp_RemapUserToLogin`, `z.usp_ChangeServerRoleOwnerToSA`) execute statements sequentially without a wrapping transaction, so earlier changes can remain applied if a later statement fails.

- **`NULL` source filters**: Passing `NULL` for `@SourceLogin` in `z.fn_BuildQueryCopyLoginPermission` returns no rows because the catalog filter compares the principal name directly to `@SourceLogin`. In `z.fn_BuildQueryCopyUserPermission`, passing `NULL` for `@SourceUser` scripts explicit permissions and role memberships for all eligible non-system principals in the current database (and ignores `@TargetUser`).
- **Target principal substitution**: Both permission generators substitute `@TargetLogin` / `@TargetUser` (when supplied) in permission statements and role membership statements (`ALTER SERVER ROLE ... ADD MEMBER ...` and `ALTER ROLE ... ADD MEMBER ...`).
- **Renamed `sa` login**: `z.usp_ChangeServerRoleOwnerToSA` transfers ownership of non-fixed server roles to the literal login name `sa`; if `sa` has been renamed, the generated `ALTER AUTHORIZATION` statement fails.
- **Orphan-user scope**: `z.usp_FixOrphanUser` remaps instance-authenticated `SQL_USER` principals whose SIDs differ from a same-named `SQL_LOGIN`; it does not create missing logins.
- **Object permission copy limits (`z.usp_CopyObjectPermission`)**: Does not start, commit, or roll back transactions (wrap calls in an explicit caller transaction when atomic rollback is needed), assumes standard SQL Server session settings (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`), and maps column-level permissions by case-sensitive (`Latin1_General_100_BIN2`) column name (callers must keep column casing consistent across source and target on case-insensitive databases). In additive mode (`@ReplaceExisting = 0`), `DENY` takes precedence over `GRANT` for the same `(principal, grantor, permission, column)`. When `@CopyOwnership = 1` and the source denies a principal that holds delegated downstream grants on the target, replaying the invalidated downstream grant fails natively.
- **User permission copy limits (`z.usp_CopyUserPermission`)**: Does not start, commit, or roll back transactions (wrap calls in an explicit caller transaction when atomic rollback is needed) and assumes standard SQL Server session settings (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`). In replace mode (`@ReplaceExisting = 1`), the target's existing plain `GRANT CONNECT` is preserved when the source has no `CONNECT` permission. When targeting a database role, `CONNECT` permissions and direct self-role membership are skipped; when targeting an existing principal, permissions on securables owned by the target, permissions on the target principal itself, and permissions delegated by the target are skipped.
- **Version constraint**: `z.fn_BuildQueryCopyUserPermission` and `z.usp_CopyUserPermission` reference `sys.external_languages` (`external_language_id`, `language`), available starting in SQL Server 2019 (15.x).
