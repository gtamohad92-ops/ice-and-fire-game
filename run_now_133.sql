-- الألقاب (المجلس المصغر، سادة الممالك، سادة العائلات) تتحدث كل ليلة دون الاعتماد على دخول اللاعبين
-- كان التحديث لا يجري إلا حين يفتح لاعب الموقع بعد منتصف الليل. الآن تجريه قاعدة البيانات نفسها في موعده.

create or replace function system_tick() returns void language plpgsql security definer set search_path = public as $$
begin
  begin perform crown_court(false); exception when others then insert into auto_event_errors (step, err) values ('crown_court', sqlerrm); end;
  begin perform resolve_tourney(); exception when others then insert into auto_event_errors (step, err) values ('resolve_tourney', sqlerrm); end;
  begin perform resolve_captures(); exception when others then insert into auto_event_errors (step, err) values ('resolve_captures', sqlerrm); end;
end $$;
revoke all on function system_tick() from public, anon, authenticated;

create temp table _r (n int, k text, v text);
insert into _r select 1, 'آخر تحديث للألقاب قبل هذا الملف', coalesce(to_char(crowned_at at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI'), '—') from court_meta where k = 1;
insert into _r select 10 + row_number() over (order by id desc), 'خطأ سابق: ' || step || ' · ' || to_char(at at time zone 'Asia/Muscat', 'MM-DD HH24:MI'), left(err, 300)
  from (select * from auto_event_errors order by id desc limit 8) e;

do $$ begin
  begin
    create extension if not exists pg_cron with schema pg_catalog;
    begin perform cron.unschedule('westeros_tick'); exception when others then null; end;
    perform cron.schedule('westeros_tick', '*/5 * * * *', 'select public.system_tick()');
    insert into _r values (50, 'التحديث التلقائي في قاعدة البيانات', 'يعمل: كل 5 دقائق، والألقاب تتحدث عند منتصف الليل بتوقيت مسقط');
  exception when others then insert into _r values (50, 'التحديث التلقائي في قاعدة البيانات', 'تعذّر: ' || sqlerrm); end;
  begin perform crown_court(true); insert into _r values (90, 'تحديث الألقاب الآن', 'تم بنجاح');
  exception when others then insert into _r values (90, 'تحديث الألقاب الآن', 'خطأ: ' || sqlerrm); end;
end $$;
insert into _r select 91, 'آخر تحديث للألقاب الآن', to_char(crowned_at at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI') from court_meta where k = 1;
select k as "البند", v as "النتيجة" from _r order by n;
