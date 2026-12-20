/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_SetSetting.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/z.usp_SetSetting.md

Sets a named text value, skips an identical value, or removes the setting when the value is null.
*/
create or alter procedure z.usp_SetSetting
(
	@Name nvarchar(200),
	@Value nvarchar(max),
	@Description nvarchar(1000) = null,
	@InsertOnly bit = 0
)
as
begin
	set nocount, xact_abort on;
	select @Name = nullif(rtrim(@Name), '')
	if @Name is null
		return;

	merge z.Settings with (holdlock) as t
	using (values (@Name, @Value, @Description)) as s (Name, Value, Description) on t.Name = s.Name
	when not matched then
		insert (Name, Value, Description) values (s.Name, s.Value, s.Description)
	when matched and s.Value is null and isnull(@InsertOnly, 0) = 0 then
		delete
	when matched and isnull(t.Value, '') <> isnull(s.Value, '') and isnull(@InsertOnly, 0) = 0 then
		update set Value = s.Value, Description = isnull(s.Description, t.Description)

	;
end
