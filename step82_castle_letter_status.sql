-- آراء القلعة: حالة رسالة الموضوع للمايستر، وإرسالها يدوياً إن لم تُرسل
create or replace function castle_topic_info(p_article bigint) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('topic', true,
    'claimed', exists (select 1 from castle_reply_rewards r where r.article_id = a.id and r.user_id = auth.uid()),
    'ends_at', a.created_at + make_interval(hours => gs('castle_topic_hours')::int),
    'closed', a.created_at + make_interval(hours => gs('castle_topic_hours')::int) < now(),
    'letter', case when is_admin() then exists (select 1 from messages m where m.title = 'آراء القلعة' and position('«' || a.title || '»' in m.body) > 0) end,
    'stars', gs('castle_reply_stars'), 'inf', gs('castle_reply_inf'), 'wood', gs('castle_reply_wood'), 'iron', gs('castle_reply_iron'), 'grain', gs('castle_reply_grain'))
  from articles a join profiles p on p.id = a.author_id
  where a.id = p_article and a.category = 'castle' and p.is_admin $$;
grant execute on function castle_topic_info(bigint) to anon, authenticated;

create or replace function admin_send_castle_letter(p_article bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select title into t from articles where id = p_article and category = 'castle';
  if t is null then raise exception 'الموضوع غير موجود'; end if;
  insert into messages (title, body) values ('آراء القلعة',
    'طرحتُ في «آراء القلعة» موضوعاً جديداً بعنوان «' || t || '».' || chr(10) || chr(10)
    || 'ويسعدني أن أقرأ آراءكم فيه، ولكل من يشارك برأيه مكافأة.' || chr(10) || chr(10)
    || 'تجدونه في صفحة المقالات.' || chr(10) || chr(10) || 'المايستر الأكبر');
end $$;
grant execute on function admin_send_castle_letter(bigint) to authenticated;
select 'تم' as "رسالة آراء القلعة";
