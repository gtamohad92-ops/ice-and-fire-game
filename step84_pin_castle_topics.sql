-- تثبيت مواضيع المايستر في «آراء القلعة» أعلى المقالات حتى انتهاء مدتها
create or replace function active_castle_topics() returns table(id bigint, ends_at timestamptz)
language sql stable security definer set search_path = public as $$
  select a.id, a.created_at + make_interval(hours => gs('castle_topic_hours')::int)
  from articles a join profiles p on p.id = a.author_id
  where a.category = 'castle' and a.status = 'approved' and p.is_admin
    and a.created_at + make_interval(hours => gs('castle_topic_hours')::int) > now()
  order by a.created_at desc $$;
grant execute on function active_castle_topics() to anon, authenticated;
select 'تم' as "تثبيت مواضيع القلعة";
