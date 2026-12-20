# Security reference

[Security](../readme.md)

Choose a script-generation function when you want SQL text to review and apply separately, a permission or principal copy procedure to synchronize security objects or preview a deployment plan, or a repair procedure to fix user-to-login mappings and server-role ownership directly. Start with [usage and examples](../usage.md) for practical workflows, and see [architecture and limitations](../architecture.md) for the execution model and operational boundaries.

## Script-Generation Functions

| Object | Responsibility |
| --- | --- |
| [z.fn_BuildQueryCopyLogin](z.fn_BuildQueryCopyLogin.md) | Scripts SQL logins (with password hashes and SIDs), Windows logins/groups, and user-defined server roles |
| [z.fn_BuildQueryCopyLoginPermission](z.fn_BuildQueryCopyLoginPermission.md) | Scripts explicit server-level permissions and server-role memberships for a login |
| [z.fn_BuildQueryCopyUserPermission](z.fn_BuildQueryCopyUserPermission.md) | Scripts explicit database-level permissions and database-role memberships for one or all eligible principals |

## Permission & Principal Copy Procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_CopyDatabasePrincipal](z.usp_CopyDatabasePrincipal.md) | Scripts or copies database roles, supported users, role memberships, and explicit role/schema ownership across same-instance databases |
| [z.usp_CopyObjectPermission](z.usp_CopyObjectPermission.md) | Copies or previews explicit object/column permissions and optional ownership between schema-scoped objects |
| [z.usp_CopyUserPermission](z.usp_CopyUserPermission.md) | Copies or previews database-scoped permissions, role memberships, and optional ownership between users or roles |

## Login & Orphan-User Repair Procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_FixOrphanUser](z.usp_FixOrphanUser.md) | Remaps orphaned instance-authenticated SQL database users to matching same-named SQL logins |
| [z.usp_RemapUserToLogin](z.usp_RemapUserToLogin.md) | Remaps database users to matching server logins using optional name-substitution rules |
| [z.usp_ChangeServerRoleOwnerToSA](z.usp_ChangeServerRoleOwnerToSA.md) | Transfers ownership of user-defined server roles to `sa` |
