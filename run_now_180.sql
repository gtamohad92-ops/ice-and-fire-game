-- فحص: آخر بطولة، وبطلها، والرسائل التي وصلته
with t as (select * from tourneys order by id desc limit 1)
select 'البطولة' as "البند",
  coalesce(t.title, '') || ' · الحالة: ' || t.status || ' · تبدأ: ' || to_char(t.starts_at at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI') ||
  ' · انتهت: ' || coalesce(to_char(t.finished_at at time zone 'Asia/Muscat', 'HH24:MI'), 'لم تنتهِ') as "التفاصيل" from t
union all
select 'البطل', coalesce((select username from profiles where id = t.champion), 'لا بطل بعد') from t
union all
select 'المشاركون', (select count(*)::text from tourney_entries e where e.tourney_id = t.id) from t
union all
select 'رسالة للبطل (قيّم المباريات)', l.title || ': ' || left(l.body, 120) || case when l.seen then ' · قرأها' else ' · لم يقرأها' end
  from t join tourney_letters l on l.user_id = t.champion and l.created_at >= t.starts_at
union all
select 'آخر خطأ في التحديث التلقائي', coalesce((select step || ': ' || left(err, 200) || ' · ' || to_char(at at time zone 'Asia/Muscat', 'HH24:MI') from auto_event_errors order by at desc limit 1), 'لا أخطاء');
