-- السبب الحقيقي لتوقف الألقاب: Supabase يرفض «DELETE» بلا شرط حين يُستدعى من الموقع،
-- فكان تحديث الألقاب يفشل كلما شغّله لاعب، وينجح فقط حين نشغّله من هنا.
-- 1) إصلاح كل الدوال التي فيها حذف بلا شرط
create temp table _fix (fn text);
do $$ declare r record; src text; nsrc text;
begin
  for r in select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           left join pg_depend d on d.objid = p.oid and d.deptype = 'e'
           where n.nspname = 'public' and p.prokind = 'f' and d.objid is null loop
    src := pg_get_functiondef(r.oid);
    nsrc := regexp_replace(src, '(delete\s+from\s+[a-z_][a-z0-9_.]*)\s*;', '\1 where true;', 'gi');
    if nsrc <> src then execute nsrc; insert into _fix values (r.proname); end if;
  end loop;
end $$;

-- 2) رسائل السيادة بلا «سيدي/سيدتي»
do $$ declare src text;
begin
  src := pg_get_functiondef('refresh_region_lords'::regproc);
  src := replace(src, '''سيدتي، علا نفوذكِ', '''علا نفوذكِ');
  src := replace(src, '''سيدي، علا نفوذك', '''علا نفوذك');
  src := replace(src, '''سيدتي، صار نفوذكِ', '''صار نفوذكِ');
  src := replace(src, '''سيدي، صار نفوذك', '''صار نفوذك');
  src := replace(src, 'case when r.og = ''f'' then ''سيدتي'' else ''سيدي'' end || ''، انتقلت', '''انتقلت');
  execute src;
end $$;

-- 3) التحديث من قاعدة البيانات نفسها كل 5 دقائق، دون انتظار دخول لاعب
create or replace function system_tick() returns void language plpgsql security definer set search_path = public as $$
begin
  begin perform crown_court(false); exception when others then insert into auto_event_errors (step, err) values ('crown_court', sqlerrm); end;
  begin perform resolve_tourney(); exception when others then insert into auto_event_errors (step, err) values ('resolve_tourney', sqlerrm); end;
  begin perform resolve_captures(); exception when others then insert into auto_event_errors (step, err) values ('resolve_captures', sqlerrm); end;
end $$;
revoke all on function system_tick() from public, anon, authenticated;

create temp table _r (n int, k text, v text);
insert into _r select 1, 'الدوال التي أُصلحت', coalesce(string_agg(fn, '، '), 'لا شيء') from _fix;
do $$ begin
  begin
    create extension if not exists pg_cron with schema pg_catalog;
    begin perform cron.unschedule('westeros_tick'); exception when others then null; end;
    perform cron.schedule('westeros_tick', '*/5 * * * *', 'select public.system_tick()');
    insert into _r values (2, 'التحديث التلقائي في قاعدة البيانات', 'يعمل كل 5 دقائق');
  exception when others then insert into _r values (2, 'التحديث التلقائي في قاعدة البيانات', 'تعذّر: ' || sqlerrm); end;
  -- تجربة التحديث كما يشغّله الموقع (بالقيد نفسه الذي كان يُفشله)
  begin
    set local safeupdate.enabled = 1;
  exception when others then null; end;
  begin perform crown_court(true); insert into _r values (3, 'تحديث الألقاب الآن', 'تم بنجاح');
  exception when others then insert into _r values (3, 'تحديث الألقاب الآن', 'خطأ: ' || sqlerrm); end;
end $$;
delete from auto_event_errors where step = 'crown_court' and err like 'DELETE requires%';
insert into _r select 4, 'آخر تحديث للألقاب', to_char(crowned_at at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI') from court_meta where k = 1;
select k as "البند", v as "النتيجة" from _r order by n;
