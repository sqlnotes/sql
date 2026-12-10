# Security troubleshooting

[Subsystem](readme.md) | [Object reference](reference/readme.md)

If a script is empty, check the source principal name and your metadata visibility. If a mapping or ownership change fails, check that the destination login exists and that you have permission to alter the selected principals. Earlier direct changes may remain applied after a later failure.

## Behavior and constraints

- A `null` `@SourceLogin` or `@SourceUser` in `z.fn_BuildQueryCopyLoginPermission` or `z.fn_BuildQueryCopyUserPermission` returns no rows because the catalog filter compares the principal name to `@SourceLogin` / `@SourceUser`.
- Both permission generators substitute `@TargetLogin` / `@TargetUser` (when supplied) in permission statements and role membership statements (`alter server role ... add member ...` and `alter role ... add member ...`).
- `z.usp_ChangeServerRoleOwnerToSA` transfers ownership of non-fixed server roles to the login named `sa`; if `sa` has been renamed, the generated `alter authorization` statement will fail.
- `z.usp_FixOrphanUser` remaps instance-authenticated `SQL_USER` principals whose SIDs differ from a same-named `SQL_LOGIN`.
- `z.usp_CopyObjectPermission` does not start, commit, or roll back transactions (wrap calls in an explicit caller transaction when atomic rollback is needed), assumes standard SQL Server session settings (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`), and maps column-level permissions by case-sensitive (`Latin1_General_100_BIN2`) column name (callers are responsible for keeping column casing consistent across source and target on case-insensitive databases). In additive mode (`@ReplaceExisting = 0`), `DENY` takes precedence over `GRANT` for the same `(principal, grantor, permission, column)`; when `@CopyOwnership = 1` and the source denies a principal that holds delegated downstream grants on the target, replaying the invalidated downstream grant fails natively.
- `z.usp_CopyUserPermission` does not start, commit, or roll back transactions (wrap calls in an explicit caller transaction when atomic rollback is needed) and assumes standard SQL Server session settings (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`). In replace mode (`@ReplaceExisting = 1`), target's existing plain `GRANT CONNECT` is preserved when the source has no `CONNECT` permission. When targeting a database role, `CONNECT` permissions and direct self-role membership are skipped; when targeting an existing principal, permissions on securables owned by the target, permissions on the target principal itself, and permissions delegated by the target are skipped.

## Version constraint

`z.fn_BuildQueryCopyUserPermission` and `z.usp_CopyUserPermission` reference `sys.external_languages` (`external_language_id`, `language`), available starting in SQL Server 2019 (15.x).
