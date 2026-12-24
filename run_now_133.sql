-- فحص: لماذا لا تتحدث الألقاب (المجلس المصغر، سادة الممالك، سادة العائلات)
create temp table _r (n int, k text, v text);
insert into _r select 1, 'اليوم بتوقيت مسقط', muscat_today()::text;
insert into _r select 2, 'آخر تحديث للألقاب', coalesce(to_char(crowned_at at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI'), '—') || ' (يوم ' || coalesce(crowned_on::text, '—') || ')' from court_meta where k = 1;
insert into _r select 3, 'آخر تشغيل للأحداث التلقائية', coalesce((select to_char(max(starts_at) at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI') from merchant_visits), '—') || ' (وصول التاجر)';
insert into _r select 10 + row_number() over (order by id desc), 'خطأ: ' || step || ' · ' || to_char(at at time zone 'Asia/Muscat', 'MM-DD HH24:MI'), left(err, 300)
  from (select * from auto_event_errors order by id desc limit 8) e;
do $$ begin
  begin perform crown_court(true); insert into _r values (90, 'تحديث الألقاب الآن', 'تم بنجاح');
  exception when others then insert into _r values (90, 'تحديث الألقاب الآن', 'خطأ: ' || sqlerrm); end;
end $$;
insert into _r select 91, 'آخر تحديث للألقاب بعد المحاولة', to_char(crowned_at at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI') from court_meta where k = 1;
select k as "البند", v as "النتيجة" from _r order by n;
