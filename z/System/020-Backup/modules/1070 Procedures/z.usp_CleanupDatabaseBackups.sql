/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Backup/modules/1070%20Procedures/z.usp_CleanupDatabaseBackups.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Backup/docs/reference/z.usp_CleanupDatabaseBackups.md

Deletes expired backup files under a folder best-effort without throwing T-SQL exceptions, optionally preserving each database's latest recovery chain and prerequisite bases for non-expired backups.
*/
create or alter procedure z.usp_CleanupDatabaseBackups
(
	@BackupFolder nvarchar(4000),
	@RetentionHours int,
	@BackupType varchar(10) = null, -- null/All = all types, or Full, Diff, Log
	@KeepLatestChain bit = 1
)
as
begin
	set nocount, xact_abort on;
	if @@trancount > 0 or @@options & 2 = 2
		return;

	declare	@IsLinux bit = z.fn_IsLinux(), @Separator nchar(1), @Root nvarchar(4000),
			@TargetTypeCode smallint, @Now datetime2(7), @UtcNow datetime2(7), @UtcOffsetSeconds int,
			@Cutoff datetime2(7), @PreFilterCutoffUtc datetime2(7),
			@Phase tinyint = 1, @Path nvarchar(4000), @HeaderJson nvarchar(max);

	select	@Root = nullif(trim(@BackupFolder), N''),
			@BackupType = upper(nullif(trim(@BackupType), '') collate Latin1_General_100_CI_AS),
			@KeepLatestChain = isnull(@KeepLatestChain, 1);

	if @RetentionHours is null or @RetentionHours <= 0 or @Root is null
		return;
	if @BackupType = 'ALL'
		select	@BackupType = null;
	if @BackupType is not null and @BackupType not in ('FULL', 'DIFF', 'LOG')
		return;

	select	@Separator = iif(@IsLinux = 1, N'/', N'\'),
			@TargetTypeCode = case @BackupType when 'FULL' then 1 when 'DIFF' then 5 when 'LOG' then 2 end,
			@Now = sysdatetime(),
			@UtcNow = sysutcdatetime();
	select	@UtcOffsetSeconds = datediff(second, @Now, @UtcNow);

	if @IsLinux = 0
		select	@Root = replace(@Root, N'/', N'\');
	while right(@Root, 1) = @Separator and len(@Root) > 1
		select	@Root = left(@Root, len(@Root) - 1);

	if @RetentionHours > datediff(hour, convert(datetime2(7), '19000101', 112), @Now)
		return;
	select	@Cutoff = dateadd(hour, -@RetentionHours, @Now);
	select	@PreFilterCutoffUtc = dateadd(minute, 1, dateadd(second, @UtcOffsetSeconds, @Cutoff));

	begin try
		if not exists (select 1 from sys.dm_os_file_exists(@Root) where file_is_a_directory = 1)
			return;
	end try
	begin catch
		return;
	end catch;

	create table #Files (Path nvarchar(4000) collate Latin1_General_100_BIN2 not null primary key, FileName nvarchar(4000) collate Latin1_General_100_BIN2, ContainerFolder nvarchar(4000) collate Latin1_General_100_BIN2, HintGroupKey nvarchar(4000) collate Latin1_General_100_BIN2, HintDatabaseKey nvarchar(128) collate Latin1_General_100_BIN2, HintBackupType smallint, HintBackupTime datetime2(7), NeedHeader bit not null default 0, Inspected bit not null default 0, IsActive bit not null default 0, GroupKey nvarchar(4000) collate Latin1_General_100_BIN2, DatabaseName nvarchar(128) collate Latin1_General_100_BIN2, MatchDbKey nvarchar(128) collate Latin1_General_100_BIN2, FamilyGUID uniqueidentifier, BackupType smallint, BackupTime datetime2(7), FirstLSN numeric(25,0), LastLSN numeric(25,0), CheckpointLSN numeric(25,0), DifferentialBaseGUID uniqueidentifier, BackupSetGUID uniqueidentifier, IsCopyOnly bit, DeleteCandidate bit not null default 0);

	begin try
		;with RawFiles as
		(
			select	distinct
					Path = e.full_filesystem_path,
					FileName = e.file_or_directory_name,
					ParentDir = iif(@IsLinux = 1, e.parent_directory, lower(replace(e.parent_directory, N'/', N'\') collate Latin1_General_100_CI_AS))
			from sys.dm_os_enumerate_filesystem(@Root, N'*') e
			where e.is_directory = 0
				and datalength(e.full_filesystem_path) <= 8000
				and datalength(e.parent_directory) <= 8000
				and (
					lower(right(e.file_or_directory_name, 4) collate Latin1_General_100_CI_AS) in (N'.bak', N'.trn')
					or lower(right(e.file_or_directory_name, 5) collate Latin1_General_100_CI_AS) = N'.diff'
				)
		), TrimmedParents as
		(
			select	Path, FileName,
					ParentDir = case
						when len(ParentDir) > 1 and right(ParentDir, 1) = @Separator then left(ParentDir, len(ParentDir) - 1)
						else ParentDir
					end
			from RawFiles
		)
		insert into #Files (Path, FileName, ContainerFolder)
			select	Path, FileName,
					case
						when p.Pos > 1 and len(ParentDir) > p.Pos and upper(right(ParentDir, p.Pos - 1) collate Latin1_General_100_CI_AS) in (N'FULL', N'DIFF', N'LOG')
							then left(ParentDir, len(ParentDir) - p.Pos)
						else ParentDir
					end
			from TrimmedParents
				cross apply (select charindex(@Separator, reverse(ParentDir)) Pos) p;
	end try
	begin catch
		return;
	end catch;

	if not exists (select 1 from #Files)
		return;

	update f
		set HintDatabaseKey = iif(@IsLinux = 1, p.DatabaseName collate Latin1_General_100_BIN2, lower(p.DatabaseName collate Latin1_General_100_CI_AS) collate Latin1_General_100_BIN2),
			HintGroupKey = f.ContainerFolder + N'|' + iif(@IsLinux = 1, p.DatabaseName collate Latin1_General_100_BIN2, lower(p.DatabaseName collate Latin1_General_100_CI_AS) collate Latin1_General_100_BIN2),
			HintBackupType = p.BackupType,
			HintBackupTime = p.BackupTime
	from #Files f
		cross apply z.fn_DecodeBackupFileName(f.FileName) p;

	update #Files
		set NeedHeader = 1
	where HintBackupType is null
		or (
			HintBackupTime < @PreFilterCutoffUtc
			and (@TargetTypeCode is null or HintBackupType = @TargetTypeCode)
		);

	if not exists (select 1 from #Files where NeedHeader = 1)
		return;

	while 1 = 1
	begin
		select	@Path = null;

		if @Phase = 1
		begin
			select	top (1) @Path = Path
			from #Files
			where NeedHeader = 1
				and Inspected = 0
			order by Path;

			if @Path is null
			begin
				update #Files
					set DeleteCandidate = 1
				where BackupType is not null
					and BackupTime < @Cutoff
					and (@TargetTypeCode is null or BackupType = @TargetTypeCode);

				if not exists (select 1 from #Files where DeleteCandidate = 1)
					return;
				if @KeepLatestChain = 0
					break;

				update f
					set IsActive = 1
				from #Files f
				where f.Inspected = 0
					and exists (
						select	1
						from #Files d
						where d.DeleteCandidate = 1
							and (
								(f.HintGroupKey is not null and d.HintGroupKey = f.HintGroupKey)
								or (f.HintDatabaseKey is not null and d.MatchDbKey = f.HintDatabaseKey)
							)
					);

				select	@Phase = 2;
				continue;
			end
		end
		else
		begin
			-- 2a. Inspect non-expired DIFFs so their DifferentialBaseGUIDs protect their FULL bases.
			select	top (1) @Path = Path
			from #Files
			where IsActive = 1
				and Inspected = 0
				and HintBackupType = 5
				and HintBackupTime >= @PreFilterCutoffUtc
			order by HintBackupTime desc, Path desc;

			-- 2b. Probe oldest + newest non-expired LOG per active group without scanning middle logs.
			if @Path is null
				select	top (1) @Path = f.Path
				from #Files f
				where f.IsActive = 1
					and f.Inspected = 0
					and f.HintBackupType = 2
					and f.HintBackupTime >= @PreFilterCutoffUtc
					and not exists (
						select	1
						from #Files x
						where x.HintGroupKey = f.HintGroupKey
							and x.BackupType = 2
							and x.BackupTime >= @Cutoff
					)
				order by f.HintBackupTime asc, f.Path asc;

			if @Path is null
				select	top (1) @Path = f.Path
				from #Files f
				where f.IsActive = 1
					and f.Inspected = 0
					and f.HintBackupType = 2
					and f.HintBackupTime >= @PreFilterCutoffUtc
					and (
						select	count(*)
						from #Files x
						where x.HintGroupKey = f.HintGroupKey
							and x.IsActive = 1
							and x.HintBackupType = 2
							and x.HintBackupTime >= @PreFilterCutoffUtc
							and x.BackupType = 2
							and x.BackupTime >= @Cutoff
					) = 1
				order by f.HintBackupTime desc, f.Path desc;

			-- 2c. Walk FULLs newest-first until latest, cutoff-window, non-expired DIFF bases, and LOG families are covered.
			if @Path is null
				select	top (1) @Path = f.Path
				from #Files f
				where f.IsActive = 1
					and f.Inspected = 0
					and f.HintBackupType = 1
					and (
						not exists (
							select	1
							from #Files rf
							where rf.HintGroupKey = f.HintGroupKey
								and rf.BackupType = 1
								and isnull(rf.IsCopyOnly, 0) = 0
								and rf.BackupTime <= @Cutoff
						)
						or exists (
							select	1
							from #Files d
							where d.BackupType = 5
								and d.BackupTime >= @Cutoff
								and d.DifferentialBaseGUID is not null
								and (d.HintGroupKey = f.HintGroupKey or d.MatchDbKey = f.HintDatabaseKey)
								and not exists (
									select	1
									from #Files rf
									where rf.BackupType = 1
										and isnull(rf.IsCopyOnly, 0) = 0
										and rf.BackupSetGUID = d.DifferentialBaseGUID
										and (rf.FamilyGUID is null or d.FamilyGUID = rf.FamilyGUID)
								)
						)
						or exists (
							select	1
							from #Files l
							where (l.HintGroupKey = f.HintGroupKey or (l.HintGroupKey is null and l.MatchDbKey = f.HintDatabaseKey))
								and l.BackupType = 2
								and l.BackupTime >= @Cutoff
								and l.FamilyGUID is not null
								and not exists (
									select	1
									from #Files rf
									where (rf.GroupKey = l.GroupKey or rf.HintGroupKey = f.HintGroupKey or (rf.HintGroupKey is null and rf.MatchDbKey = f.HintDatabaseKey))
										and rf.BackupType = 1
										and isnull(rf.IsCopyOnly, 0) = 0
										and rf.BackupTime <= @Cutoff
										and rf.FamilyGUID = l.FamilyGUID
								)
						)
					)
				order by f.HintBackupTime desc, f.Path desc;

			-- 2d. Walk expired DIFFs newest-first to resolve latest DIFF and cutoff-window DIFF anchors.
			if @Path is null
				select	top (1) @Path = f.Path
				from #Files f
				where f.IsActive = 1
					and f.Inspected = 0
					and f.HintBackupType = 5
					and f.HintBackupTime < @PreFilterCutoffUtc
					and (
						exists (
							select	1
							from (
								select	top (1) rf.HintBackupTime, rf.BackupSetGUID, rf.GroupKey
								from #Files rf
								where (rf.HintGroupKey = f.HintGroupKey or (rf.HintGroupKey is null and rf.MatchDbKey = f.HintDatabaseKey))
									and rf.BackupType = 1
									and isnull(rf.IsCopyOnly, 0) = 0
								order by rf.BackupTime desc, rf.LastLSN desc, rf.Path desc
							) lrf
							where (lrf.HintBackupTime is null or f.HintBackupTime >= lrf.HintBackupTime)
								and not exists (
									select	1
									from #Files d
									where d.GroupKey = lrf.GroupKey
										and d.BackupType = 5
										and lrf.BackupSetGUID is not null
										and d.DifferentialBaseGUID = lrf.BackupSetGUID
								)
						)
						or exists (
							select	1
							from #Files l
								cross apply (
									select	top (1) wrf.HintBackupTime, wrf.BackupSetGUID, wrf.GroupKey
									from #Files wrf
									where (wrf.HintGroupKey = f.HintGroupKey or (wrf.HintGroupKey is null and wrf.MatchDbKey = f.HintDatabaseKey))
										and wrf.BackupType = 1
										and isnull(wrf.IsCopyOnly, 0) = 0
										and wrf.BackupTime <= @Cutoff
										and (l.FamilyGUID is null or wrf.FamilyGUID = l.FamilyGUID)
									order by wrf.BackupTime desc, wrf.LastLSN desc, wrf.Path desc
								) wrf
							where (l.HintGroupKey = f.HintGroupKey or (l.HintGroupKey is null and l.MatchDbKey = f.HintDatabaseKey))
								and l.BackupType = 2
								and l.BackupTime >= @Cutoff
								and (wrf.HintBackupTime is null or f.HintBackupTime >= wrf.HintBackupTime)
								and not exists (
									select	1
									from #Files d
									where d.GroupKey = wrf.GroupKey
										and d.BackupType = 5
										and d.BackupTime <= @Cutoff
										and wrf.BackupSetGUID is not null
										and d.DifferentialBaseGUID = wrf.BackupSetGUID
								)
						)
						or (
							not exists (
								select	1
								from #Files rf
								where (rf.HintGroupKey = f.HintGroupKey or (rf.HintGroupKey is null and rf.MatchDbKey = f.HintDatabaseKey))
									and rf.BackupType = 1
									and isnull(rf.IsCopyOnly, 0) = 0
							)
							and not exists (
								select	1
								from #Files kd
								where (kd.HintGroupKey = f.HintGroupKey or (kd.HintGroupKey is null and kd.MatchDbKey = f.HintDatabaseKey))
									and kd.BackupType = 5
									and kd.BackupTime <= @Cutoff
							)
						)
					)
				order by f.HintBackupTime desc, f.Path desc;

			-- 2e. Fall back to reading remaining non-expired LOGs only when multiple FamilyGUIDs share one folder.
			if @Path is null
				select	top (1) @Path = f.Path
				from #Files f
				where f.IsActive = 1
					and f.Inspected = 0
					and f.HintBackupType = 2
					and f.HintBackupTime >= @PreFilterCutoffUtc
					and (
						select	count(distinct x.FamilyGUID)
						from #Files x
						where x.HintGroupKey = f.HintGroupKey
							and x.FamilyGUID is not null
					) > 1
				order by f.HintBackupTime desc, f.Path desc;

			if @Path is null
				break;
		end

		update #Files
			set Inspected = 1
		where Path = @Path collate Latin1_General_100_BIN2;

		select	@HeaderJson = null;
		begin try
			exec z.usp_ReadBackupHeader @BackupFile = @Path, @HeaderJson = @HeaderJson output, @ReturnResult = 0;
			if (select count(*) from z.fn_DecodeBackupHeader(@HeaderJson)) = 1
				update f
					set GroupKey = isnull(lower(h.ServerName collate Latin1_General_100_CI_AS), N'') collate Latin1_General_100_BIN2 + N'|' + h.DatabaseName collate Latin1_General_100_BIN2,
						DatabaseName = h.DatabaseName collate Latin1_General_100_BIN2,
						MatchDbKey = iif(@IsLinux = 1, h.DatabaseName collate Latin1_General_100_BIN2, lower(h.DatabaseName collate Latin1_General_100_CI_AS) collate Latin1_General_100_BIN2),
						FamilyGUID = h.FamilyGUID,
						BackupType = h.BackupType,
						BackupTime = h.BackupFinishDate,
						FirstLSN = h.FirstLSN,
						LastLSN = h.LastLSN,
						CheckpointLSN = h.CheckpointLSN,
						DifferentialBaseGUID = h.DifferentialBaseGUID,
						BackupSetGUID = h.BackupSetGUID,
						IsCopyOnly = isnull(h.IsCopyOnly, 0)
				from #Files f
					cross join z.fn_DecodeBackupHeader(@HeaderJson) h
				where f.Path = @Path collate Latin1_General_100_BIN2
					and h.DatabaseName is not null
					and h.BackupType in (1, 2, 5)
					and isnull(h.IsDamaged, 1) = 0
					and isnull(h.IsSnapshot, 1) = 0
					and isnull(h.HasIncompleteMetaData, 1) = 0;
		end try
		begin catch
		end catch;
	end

	if @KeepLatestChain = 1
	begin
		;with ActiveGroups as
		(
			select	distinct GroupKey
			from #Files
			where DeleteCandidate = 1
		), RankedAnyFulls as
		(
			select	f.GroupKey, f.Path, f.FamilyGUID, f.FirstLSN,
					AnyRank = row_number() over (partition by f.GroupKey order by f.BackupTime desc, f.LastLSN desc, f.Path desc)
			from #Files f
				inner join ActiveGroups a on a.GroupKey = f.GroupKey
			where f.BackupType = 1
		), KeptAnyFulls as
		(
			select	GroupKey, Path, FamilyGUID, FirstLSN
			from RankedAnyFulls
			where AnyRank = 1
		), RankedRealFulls as
		(
			select	f.GroupKey, f.Path, f.FamilyGUID, f.BackupSetGUID, f.FirstLSN,
					RealRank = row_number() over (partition by f.GroupKey order by f.BackupTime desc, f.LastLSN desc, f.Path desc)
			from #Files f
				inner join ActiveGroups a on a.GroupKey = f.GroupKey
			where f.BackupType = 1
				and isnull(f.IsCopyOnly, 0) = 0
		), KeptRealFulls as
		(
			select	GroupKey, Path, FamilyGUID, BackupSetGUID, FirstLSN
			from RankedRealFulls
			where RealRank = 1
		), RankedDiffs as
		(
			select	d.GroupKey, d.Path, d.FamilyGUID, d.LastLSN,
					DiffRank = row_number() over (partition by d.GroupKey order by d.LastLSN desc, d.BackupTime desc, d.Path desc)
			from #Files d
				inner join ActiveGroups a on a.GroupKey = d.GroupKey
				left join KeptRealFulls krf on krf.GroupKey = d.GroupKey
			where d.BackupType = 5
				and (
					krf.GroupKey is null
					or (krf.BackupSetGUID is not null and d.DifferentialBaseGUID = krf.BackupSetGUID)
				)
		), KeptDiffs as
		(
			select	GroupKey, Path, FamilyGUID, LastLSN
			from RankedDiffs
			where DiffRank = 1
		), NonExpiredDiffBases as
		(
			select	distinct f.Path
			from #Files d
				inner join ActiveGroups a on a.GroupKey = d.GroupKey
				inner join #Files f
					on f.GroupKey = d.GroupKey
					and f.BackupType = 1
					and isnull(f.IsCopyOnly, 0) = 0
					and f.BackupSetGUID is not null
					and d.DifferentialBaseGUID = f.BackupSetGUID
					and (f.FamilyGUID is null or d.FamilyGUID = f.FamilyGUID)
			where d.BackupType = 5
				and d.BackupTime >= @Cutoff
		), WindowLogFamilies as
		(
			select	distinct f.GroupKey,
					FamilyKey = coalesce(f.FamilyGUID, convert(uniqueidentifier, '00000000-0000-0000-0000-000000000000'))
			from #Files f
				inner join ActiveGroups a on a.GroupKey = f.GroupKey
			where f.BackupType = 2
				and f.BackupTime >= @Cutoff
		), RankedWindowAnyFulls as
		(
			select	f.GroupKey, a.FamilyKey, f.Path, f.FamilyGUID, f.FirstLSN,
					AnyRank = row_number() over (partition by f.GroupKey, a.FamilyKey order by f.BackupTime desc, f.LastLSN desc, f.Path desc)
			from #Files f
				inner join WindowLogFamilies a
					on a.GroupKey = f.GroupKey
					and coalesce(f.FamilyGUID, convert(uniqueidentifier, '00000000-0000-0000-0000-000000000000')) = a.FamilyKey
			where f.BackupType = 1
				and f.BackupTime <= @Cutoff
		), KeptWindowAnyFulls as
		(
			select	GroupKey, FamilyKey, Path, FamilyGUID, FirstLSN
			from RankedWindowAnyFulls
			where AnyRank = 1
		), RankedWindowRealFulls as
		(
			select	f.GroupKey, a.FamilyKey, f.Path, f.FamilyGUID, f.BackupSetGUID, f.FirstLSN,
					RealRank = row_number() over (partition by f.GroupKey, a.FamilyKey order by f.BackupTime desc, f.LastLSN desc, f.Path desc)
			from #Files f
				inner join WindowLogFamilies a
					on a.GroupKey = f.GroupKey
					and coalesce(f.FamilyGUID, convert(uniqueidentifier, '00000000-0000-0000-0000-000000000000')) = a.FamilyKey
			where f.BackupType = 1
				and isnull(f.IsCopyOnly, 0) = 0
				and f.BackupTime <= @Cutoff
		), KeptWindowRealFulls as
		(
			select	GroupKey, FamilyKey, Path, FamilyGUID, BackupSetGUID, FirstLSN
			from RankedWindowRealFulls
			where RealRank = 1
		), RankedWindowDiffs as
		(
			select	d.GroupKey, a.FamilyKey, d.Path, d.FamilyGUID, d.LastLSN,
					DiffRank = row_number() over (partition by d.GroupKey, a.FamilyKey order by d.LastLSN desc, d.BackupTime desc, d.Path desc)
			from #Files d
				inner join WindowLogFamilies a
					on a.GroupKey = d.GroupKey
					and coalesce(d.FamilyGUID, convert(uniqueidentifier, '00000000-0000-0000-0000-000000000000')) = a.FamilyKey
				left join KeptWindowRealFulls krf
					on krf.GroupKey = d.GroupKey
					and krf.FamilyKey = a.FamilyKey
			where d.BackupType = 5
				and d.BackupTime <= @Cutoff
				and (
					krf.GroupKey is null
					or (krf.BackupSetGUID is not null and d.DifferentialBaseGUID = krf.BackupSetGUID)
				)
		), KeptWindowDiffs as
		(
			select	GroupKey, FamilyKey, Path, FamilyGUID, LastLSN
			from RankedWindowDiffs
			where DiffRank = 1
		), ChainAnchors as
		(
			select	a.GroupKey,
					FullPath = iif(kd.Path is not null, krf.Path, kaf.Path),
					DiffPath = kd.Path,
					ChainFamilyGUID = iif(kd.Path is not null, coalesce(krf.FamilyGUID, kd.FamilyGUID), kaf.FamilyGUID),
					LogCutoffLSN = coalesce(kd.LastLSN, kaf.FirstLSN)
			from ActiveGroups a
				left join KeptAnyFulls kaf on kaf.GroupKey = a.GroupKey
				left join KeptRealFulls krf on krf.GroupKey = a.GroupKey
				left join KeptDiffs kd on kd.GroupKey = a.GroupKey
			where kd.Path is not null or kaf.Path is not null
			union all
			select	a.GroupKey,
					FullPath = iif(kd.Path is not null, krf.Path, kaf.Path),
					DiffPath = kd.Path,
					ChainFamilyGUID = iif(kd.Path is not null, coalesce(krf.FamilyGUID, kd.FamilyGUID), kaf.FamilyGUID),
					LogCutoffLSN = coalesce(kd.LastLSN, kaf.FirstLSN)
			from WindowLogFamilies a
				left join KeptWindowAnyFulls kaf on kaf.GroupKey = a.GroupKey and kaf.FamilyKey = a.FamilyKey
				left join KeptWindowRealFulls krf on krf.GroupKey = a.GroupKey and krf.FamilyKey = a.FamilyKey
				left join KeptWindowDiffs kd on kd.GroupKey = a.GroupKey and kd.FamilyKey = a.FamilyKey
			where kd.Path is not null or kaf.Path is not null
		)
		update f
			set DeleteCandidate = 0
		from #Files f
		where f.DeleteCandidate = 1
			and (
				exists (
					select	1
					from ChainAnchors ca
					where ca.GroupKey = f.GroupKey
						and (
							f.Path = ca.FullPath
							or f.Path = ca.DiffPath
							or (
								f.BackupType = 2
								and (ca.ChainFamilyGUID is null or f.FamilyGUID = ca.ChainFamilyGUID)
								and f.LastLSN >= ca.LogCutoffLSN
							)
						)
				)
				or exists (select 1 from NonExpiredDiffBases db where db.Path = f.Path)
			);
	end

	declare cDeletions cursor local fast_forward for
		select	Path
		from #Files
		where DeleteCandidate = 1
		order by BackupTime, Path;
	open cDeletions;
	fetch next from cDeletions into @Path;
	while @@fetch_status = 0
	begin
		begin try
			if exists (select 1 from sys.dm_os_file_exists(@Path) where file_exists = 1)
				exec master.sys.xp_delete_files @Path;
		end try
		begin catch
		end catch;
		fetch next from cDeletions into @Path;
	end
	close cDeletions;
	deallocate cDeletions;
end
go
