/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_CopyDatabaseSync.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/copy-database.md#zusp_copydatabasesync

Synchronizes all active prepared tables in a CopyDatabase campaign by delegating to
z.usp_SyncPublication outside any caller transaction.
*/
create or alter procedure z.usp_CopyDatabaseSync
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@RaiseError bit = 0
)
as
begin
	set nocount, xact_abort on;
	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'z.usp_CopyDatabaseSync cannot be executed inside an active transaction or with implicit transactions on.', 1;

	declare	@IsRaiseError bit = isnull(@RaiseError, 0),
			@ResolvedPubID int;

	exec z.usp_CopyDatabaseResolvePublication	@PublicationID = @PublicationID,
												@PublicationName = @PublicationName,
												@ResolvedPubID = @ResolvedPubID output;

	if exists (
					select	1
					from z.SyncConfig c
						left join z.SyncProgress g on g.ConfigID = c.ConfigID
					where c.PublicationID = @ResolvedPubID
						and c.IsActive = 1
						and isnull(try_convert(nvarchar(50), g.Param5), N'') <> N'Prepared'
				)
		throw 50000, 'CopyDatabase publication contains active configs that are not in Prepared state.', 1;

	if not exists (
						select	1
						from z.v_SyncProgress p
						where p.PublicationID = @ResolvedPubID
							and p.IsActive = 1
							and try_convert(nvarchar(50), p.Param5) = N'Prepared'
					)
	begin
		print 'No active prepared database-copy configs found to synchronize.';
		return;
	end;

	exec z.usp_SyncPublication	@PublicationID = @ResolvedPubID,
								@RaiseError = @IsRaiseError;
end
go
