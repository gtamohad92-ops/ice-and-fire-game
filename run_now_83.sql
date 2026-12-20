-- نسخة احتياطية كاملة يحمّلها المايستر الأكبر من لوحته
create or replace function admin_backup() returns json
language plpgsql stable security definer set search_path = public as $$
declare r jsonb := '{}'::jsonb; t text; v jsonb;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r' and c.relname not in ('activity_log') order by 1 loop
    execute format('select coalesce(jsonb_agg(x), ''[]''::jsonb) from %I x', t) into v;
    r := r || jsonb_build_object(t, v);
  end loop;
  return json_build_object('site', 'عالم الجليد والنار', 'taken_at', now(), 'tables', r);
end $$;
grant execute on function admin_backup() to authenticated;
select 'تم' as "النسخة الاحتياطية";
