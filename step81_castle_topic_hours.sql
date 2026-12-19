-- مدة لمواضيع «آراء القلعة»، يُغلق بعدها باب الردود
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('castle_topic_hours', 72, 'مدة موضوع آراء القلعة (ساعات)', 'articles', 59, 1, 720)
on conflict (key) do nothing;

CREATE OR REPLACE FUNCTION public.add_comment(p_article bigint, p_body text, p_parent bigint DEFAULT NULL::bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; a articles; nid bigint; par article_comments; top bigint; rto uuid; rname text;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid();
  if not found then raise exception 'سجّل الدخول لترد'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  select * into a from articles where id = p_article;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  if a.category = 'castle' and not me.is_admin and a.created_at + make_interval(hours => gs('castle_topic_hours')::int) < now()
     and exists (select 1 from profiles where id = a.author_id and is_admin) then
    raise exception 'أُغلق باب الآراء في هذا الموضوع';
  end if;
  if p_parent is not null then
    select * into par from article_comments where id = p_parent and article_id = p_article;
    if not found then raise exception 'الرد غير موجود'; end if;
    top := coalesce(par.parent_id, par.id); rto := par.author_id;
    select case when is_admin then 'المايستر الأكبر' else username end into rname from profiles where id = rto;
  end if;
  p_body := trim(p_body);
  if char_length(p_body) < 2 or char_length(p_body) > 1000 then raise exception 'الرد من حرفين إلى 1000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p_body)) > 0) then
    raise exception 'الرد يحتوي على ألفاظ غير لائقة، عدّله ثم أرسله';
  end if;
  if not me.is_admin and (select count(*) from article_comments where author_id = me.id and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'أرسلت ردوداً كثيرة، انتظر قليلاً';
  end if;
  insert into article_comments (article_id, author_id, body, parent_id, reply_to_name) values (p_article, me.id, p_body, top, rname) returning id into nid;
  if rto is not null and rto <> me.id then
    insert into comment_notifs (user_id, comment_id, kind) values (rto, nid, 'reply') on conflict do nothing;
  end if;
  if a.author_id <> me.id and a.author_id is distinct from rto then
    insert into comment_notifs (user_id, comment_id, kind) values (a.author_id, nid, 'article') on conflict do nothing;
  end if;
  if a.category = 'castle' and not me.is_admin and exists (select 1 from profiles where id = a.author_id and is_admin) then
    insert into castle_reply_rewards (article_id, user_id, comment_id) values (a.id, me.id, nid) on conflict do nothing;
    if found then
      perform gift_apply(me.id, gs('castle_reply_stars')::bigint, gs('castle_reply_wood')::int, gs('castle_reply_iron')::int, gs('castle_reply_grain')::int, 0, '{}'::jsonb, 0);
      if gs('castle_reply_inf') > 0 then perform inf_tag('castle_reply', a.title); update profiles set influence = influence + gs('castle_reply_inf')::int where id = me.id; end if;
    end if;
  end if;
  perform log_act(me.id, 'article', 'ردّ على ' || case when rname is not null then rname || ' في ' else '' end || 'مقال «' || a.title || '»: ' || left(p_body, 80));
  return nid;
end $function$;

create or replace function castle_topic_info(p_article bigint) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('topic', true,
    'claimed', exists (select 1 from castle_reply_rewards r where r.article_id = a.id and r.user_id = auth.uid()),
    'ends_at', a.created_at + make_interval(hours => gs('castle_topic_hours')::int),
    'closed', a.created_at + make_interval(hours => gs('castle_topic_hours')::int) < now(),
    'stars', gs('castle_reply_stars'), 'inf', gs('castle_reply_inf'), 'wood', gs('castle_reply_wood'), 'iron', gs('castle_reply_iron'), 'grain', gs('castle_reply_grain'))
  from articles a join profiles p on p.id = a.author_id
  where a.id = p_article and a.category = 'castle' and p.is_admin $$;

create or replace function castle_topic_letter() returns trigger
language plpgsql security definer set search_path = public as $$
declare h int := gs('castle_topic_hours')::int;
begin
  if new.category = 'castle' and new.status = 'approved' and exists (select 1 from profiles where id = new.author_id and is_admin) then
    insert into messages (title, body) values ('آراء القلعة',
      'طرحتُ في «آراء القلعة» موضوعاً جديداً بعنوان «' || new.title || '».' || chr(10) || chr(10)
      || 'ويسعدني أن أقرأ آراءكم فيه، ولكل من يشارك برأيه مكافأة. ويبقى باب الآراء مفتوحاً '
      || case when h % 24 = 0 then case h / 24 when 1 then 'يوماً واحداً' when 2 then 'يومين' when 3 then 'ثلاثة أيام' when 4 then 'أربعة أيام' when 5 then 'خمسة أيام' when 6 then 'ستة أيام' when 7 then 'سبعة أيام' when 8 then 'ثمانية أيام' when 9 then 'تسعة أيام' when 10 then 'عشرة أيام' else (h / 24) || ' يوماً' end
              else h || ' ساعة' end || '، ثم يُغلق.' || chr(10) || chr(10)
      || 'تجدونه في صفحة المقالات.' || chr(10) || chr(10) || 'المايستر الأكبر');
  end if;
  return new;
end $$;
select 'تم' as "مدة آراء القلعة";
