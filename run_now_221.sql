-- فحص فقط، لا يغيّر شيئاً: آخر المقالات المنشورة، وهل وصلت مكافأتها، وسبب عدم وصولها
select p.username as "الكاتب",
  left(a.title, 40) as "المقال",
  to_char(a.created_at at time zone 'Asia/Muscat', 'MM-DD HH24:MI') as "وقت النشر",
  a.word_count as "الكلمات",
  a.reward_stars as "نجوم المكافأة",
  case
    when a.reward_held then 'محجوزة لأن المقال مشبوه'
    when a.stripped_at is not null then 'سحبتَها بزر بلا مكافأة'
    when a.reward_stars > 0 and exists (select 1 from direct_messages d where d.to_id = a.author_id and d.body like '§gift:%' and d.body like '%' || replace(a.title, '%', '') || '%' and d.created_at between a.created_at - interval '1 minute' and a.created_at + interval '5 minutes') then 'وصلت'
    when a.reward_stars > 0 then 'سُجّلت ولم أجد رسالتها'
    when (select count(*) from articles b where b.author_id = a.author_id and b.id <> a.id and b.created_at between a.created_at - interval '1 day' and a.created_at and (b.reward_stars > 0 or b.reward_held or b.stripped_at is not null)) >= gs('articles_rewarded_per_day')
      then 'تجاوز حد المقالات المكافأة في 24 ساعة'
    else 'كلماته مكررة كثيراً فلا مكافأة'
  end as "المكافأة",
  (select count(*) from articles b where b.author_id = a.author_id and b.id <> a.id and b.created_at between a.created_at - interval '1 day' and a.created_at) as "مقالاته قبله في 24 ساعة",
  case when a.write_tracked then case when coalesce((write_verdict(a)->>'sus')::boolean, false) then 'مشبوه' else 'طبيعي' end else 'غير مراقب' end as "المراقبة"
from articles a join profiles p on p.id = a.author_id
where a.status = 'approved' and not p.is_admin and a.created_at > now() - interval '3 days'
order by a.created_at desc
limit 40;
