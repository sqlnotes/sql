/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_SetSetting.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/settings.md

Sets a named text value, skips an identical value, or removes the setting when the value is null.
*/
create or alter procedure z.usp_SetSetting
(
	@Name nvarchar(200),
	@Value nvarchar(max),
	@Description nvarchar(1000) = null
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
	when matched and (t.Value is null and s.Value is not null or t.Value is not null and s.Value is null or t.Value <> s.Value) then
		update set Value = s.Value, Description = isnull(s.Description, t.Description)
	when matched and s.Value is null then
		delete
	;
end
