-- سيد العائلة الجديد يصير عضواً في تحالف عائلته تلقائياً، فتظهر له أدوات السيد
insert into alliance_members (user_id, family_code)
  select family_head_id(fa.family_code), fa.family_code from family_alliances fa where family_head_id(fa.family_code) is not null
on conflict (user_id) do update set family_code = excluded.family_code;
do $$ declare src text;
begin
  src := pg_get_functiondef('my_alliance()'::regprocedure);
  if position('head_auto_join' in src) = 0 then
    src := replace(src, '  hid := family_head_id(me.family_code);', '  hid := family_head_id(me.family_code);
  -- head_auto_join
  if hid = me.id and exists (select 1 from family_alliances where family_code = me.family_code) then
    insert into alliance_members (user_id, family_code) values (me.id, me.family_code) on conflict (user_id) do update set family_code = excluded.family_code;
  end if;');
    execute src;
  end if;
end $$;
select f.name_ar as "العائلة", p.username as "سيدها في التحالف" from family_alliances fa join families f on f.code = fa.family_code
  join alliance_members m on m.family_code = fa.family_code and m.user_id = family_head_id(fa.family_code) join profiles p on p.id = m.user_id;
