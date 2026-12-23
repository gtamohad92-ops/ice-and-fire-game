-- فحص فقط: لا يغيّر شيئاً في الموقع. أرسل لي صورة النتيجة.
select 'مقال' as "النوع", to_char(a.created_at at time zone 'Asia/Muscat', 'MM-DD HH24:MI') as "الوقت",
  left(a.title, 40) || ' · ' || a.status || ' · مكافأة ' || a.reward_stars ||
  case when exists (select 1 from direct_messages d where d.to_id = a.author_id and d.body like '§gift:%' and d.created_at between a.created_at - interval '1 minute' and a.created_at + interval '5 minutes')
       then ' · وصلته رسالة المكافأة' else ' · لم تصله رسالة' end as "التفاصيل"
from (select * from articles order by id desc limit 6) a
union all
select 'خطأ تلقائي', to_char(e.at at time zone 'Asia/Muscat', 'MM-DD HH24:MI'), e.step || ': ' || left(e.err, 120)
from (select * from auto_event_errors order by id desc limit 6) e
union all
select 'آخر رسالة بين لاعبين', to_char(max(created_at) at time zone 'Asia/Muscat', 'MM-DD HH24:MI'), count(*) filter (where created_at > now() - interval '1 hour') || ' رسالة في آخر ساعة' from direct_messages
union all
select 'آخر معركة', to_char(max(created_at) at time zone 'Asia/Muscat', 'MM-DD HH24:MI'), count(*) filter (where created_at > now() - interval '1 hour') || ' معركة في آخر ساعة' from battles
union all
select 'آخر تسجيل دخول', to_char(max(last_seen) at time zone 'Asia/Muscat', 'MM-DD HH24:MI'), count(*) filter (where last_seen > now() - interval '15 minutes') || ' لاعباً في آخر 15 دقيقة' from profiles;
