-- ===== النشر التلقائي للمقالات: 100 كلمة على الأقل، 5 في اليوم، وساعتان بين كل مقالين =====
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('article_gap_hours', 2, 'الساعات بين كل مقالين للاعب', 'articles', 2, 0, 24),
  ('publish_min_words', 100, 'أقل عدد كلمات لنشر المقال', 'articles', 3, 1, 2000)
on conflict (key) do nothing;
update game_settings set value = 5 where key in ('articles_per_day', 'articles_rewarded_per_day');

CREATE OR REPLACE FUNCTION public.articles_before_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare words text[]; n int; uniq int; r bigint := 0; inf bigint := 0; today_count int; t weekly_topics; k int; res jsonb := null;
begin
  perform assert_open();
  if (select count(*) from articles where author_id = auth.uid() and created_at > now() - interval '1 day') >= gs('articles_per_day') then
    raise exception 'وصلت إلى الحد اليومي: % مقالات في اليوم', gs('articles_per_day')::int;
  end if;
  if not is_admin() and exists (select 1 from articles where author_id = auth.uid() and status <> 'rejected'
       and created_at > now() - make_interval(hours => gs('article_gap_hours')::int)) then
    raise exception 'يمكنك نشر مقالك القادم بعد %', (select case when m >= 60 then (m / 60) || ' ساعة و' || (m % 60) || ' دقيقة' else greatest(m, 1) || ' دقيقة' end
      from (select ceil(extract(epoch from (max(created_at) + make_interval(hours => gs('article_gap_hours')::int) - now())) / 60)::int m
            from articles where author_id = auth.uid() and status <> 'rejected') z);
  end if;
  new.author_id := auth.uid();
  new.title := trim(new.title);
  new.body := trim(new.body);
  if char_length(new.title) < 3 or char_length(new.title) > 120 then raise exception 'العنوان من 3 إلى 120 حرفاً'; end if;
  if char_length(new.body) > 40000 then raise exception 'المقال طويل جداً'; end if;

  -- موضوع الأسبوع: يُقبل فقط إذا كان هو الموضوع الحالي
  if new.topic_id is not null then
    t := current_topic();
    if t.id is null or t.id <> new.topic_id then new.topic_id := null; end if;
  end if;

  words := regexp_split_to_array(lower(new.body), '\s+');
  n := coalesce(array_length(words, 1), 0);
  select count(distinct w) into uniq from unnest(words) w;
  if n < gs('publish_min_words') and not is_admin() then raise exception 'المقال أقل من % كلمة، فلا يُنشر. وعدد كلماته الآن %', gs('publish_min_words')::int, n; end if;
  select count(*) into today_count from articles
   where author_id = auth.uid() and reward_stars > 0 and created_at > now() - interval '1 day';

  if uniq >= n * 0.4 and today_count < gs('articles_rewarded_per_day') then
    k := floor(n / 100.0)::int;
    r := k * 10; inf := greatest(0, k - 2);
    res := jsonb_build_object('wood', k * 2, 'iron', k, 'grain', k * 2, 'horses', case when k >= 10 then 1 else 0 end);
    if new.topic_id is not null and k > 0 then
      r := r + gs('topic_reward');
      res := jsonb_build_object('wood', k * 4, 'iron', k * 2, 'grain', k * 4, 'horses', case when k >= 10 then 2 else 0 end);
    end if;
  end if;

  new.word_count := n;
  new.status := 'approved';
  new.prop_res := res;
  new.reward_stars := r;
  new.influence_total := inf;
  new.like_reward_stars := 0;
  new.rewarded_likes := 0;
  new.rewarded_views := 0;
  new.view_count := 0;
  new.best_award := false;
  new.created_at := now();
  new.approved_at := case when new.status = 'approved' then now() end;
  return new;
end $function$;


create or replace function publish_rewards(new articles) returns void
language plpgsql security definer set search_path = public as $$
declare w int := coalesce((new.prop_res->>'wood')::int, 0); i int := coalesce((new.prop_res->>'iron')::int, 0);
        g int := coalesce((new.prop_res->>'grain')::int, 0); h int := coalesce((new.prop_res->>'horses')::int, 0); who profiles;
begin
  perform inf_tag(case when new.topic_id is not null then 'topic' else 'article' end, new.title);
  if new.reward_stars > 0 or new.influence_total > 0 then
    update profiles set treasury_stars = treasury_stars + new.reward_stars, influence = influence + new.influence_total where id = new.author_id;
  end if;
  if w + i + g + h > 0 then perform add_resources(new.author_id, w, i, g, h); end if;
  select * into who from profiles where id = new.author_id;
  if not who.is_admin and new.reward_stars + w + i + g + h + new.influence_total > 0 then
    insert into direct_messages (from_id, to_id, body) values (maester_id(), new.author_id, '§gift:' || jsonb_build_object('maester', true, 'stars', new.reward_stars,
      'wood', w, 'iron', i, 'grain', g, 'horses', h, 'units', '{}'::jsonb, 'inf', new.influence_total,
      'note', 'نُشر مقال' || case when who.gender = 'f' then 'كِ' else 'ك' end || ' «' || new.title || '» في صفحة المقالات، وهذه مكافأته.')::text);
  end if;
end $$;
create or replace function articles_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'approved' then perform publish_rewards(new); end if;
  return new;
end $$;

-- حذف المقال المنشور مع الأسباب وسحب مكافأته
create or replace function admin_remove_article(p_id bigint, p_reasons text[] default '{}', p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare a articles; g text; k text; body text; rs text := ''; x text;
        w int; i int; gr int; h int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  perform inf_tag('removed', a.title);
  update profiles set
    treasury_stars = greatest(0, treasury_stars - a.reward_stars - a.like_reward_stars - case when a.best_award then 2940 else 0 end),
    influence = greatest(0, influence - a.influence_total)
  where id = a.author_id;
  w := coalesce((a.prop_res->>'wood')::int, 0); i := coalesce((a.prop_res->>'iron')::int, 0); gr := coalesce((a.prop_res->>'grain')::int, 0); h := coalesce((a.prop_res->>'horses')::int, 0);
  update player_resources set wood = greatest(0, wood - w), iron = greatest(0, iron - i), grain = greatest(0, grain - gr), horses = greatest(0, horses - h) where user_id = a.author_id;
  update articles set status = 'rejected' where id = p_id;
  select gender into g from profiles where id = a.author_id;
  k := case when g = 'f' then 'كِ' else 'ك' end;
  foreach x in array coalesce(p_reasons, '{}') loop
    if length(trim(x)) > 0 then rs := rs || chr(10) || '• ' || left(trim(x), 300); end if;
  end loop;
  body := 'حُذف مقال' || k || ' «' || a.title || '» من الموقع، وسُحبت مكافأته.';
  if rs <> '' then body := body || chr(10) || chr(10) || 'وذلك للأسباب التالية:' || rs; end if;
  if length(trim(coalesce(p_note, ''))) > 0 then body := body || chr(10) || chr(10) || left(trim(p_note), 600); end if;
  body := body || chr(10) || chr(10) || 'نحرص في عالم الجليد والنار على أن يكون كل ما يُنشر فيه على مستوى يليق بقرّائه. ونرحّب بمقال' || k || ' القادم، فأبواب النشر مفتوحة دائماً.';
  perform maester_letter(a.author_id, body);
end $$;
grant execute on function publish_rewards(articles) to postgres;
grant execute on function admin_remove_article(bigint, text[], text) to authenticated;

-- المقالات المنشورة للمايستر
create or replace function admin_published(p_days int default 7) returns table (id bigint, title text, author_id uuid, author text, family_code text, category text, word_count int,
  approved_at timestamptz, view_count int, likes bigint, comments bigint, reward_stars bigint, topic boolean, seen boolean, excerpt text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select a.id, a.title, a.author_id, p.username, p.family_code, a.category, a.word_count, a.approved_at, a.view_count,
    (select count(*) from likes l where l.article_id = a.id), (select count(*) from article_comments c where c.article_id = a.id), a.reward_stars,
    a.topic_id is not null, exists (select 1 from maester_read r where r.article_id = a.id), left(a.body, 240)
  from articles a join profiles p on p.id = a.author_id
  where a.status = 'approved' and a.approved_at > now() - make_interval(days => greatest(1, p_days))
  order by a.approved_at desc limit 500;
end $$;
grant execute on function admin_published(int) to authenticated;

-- المقالات العالقة بانتظار الاعتماد تُنشر الآن بمكافأتها المعتادة
do $$
declare r articles; k int;
begin
  for r in select * from articles where status = 'pending' order by id loop
    k := floor(coalesce(r.word_count, 0) / 100.0)::int;
    if coalesce(r.word_count, 0) < gs('publish_min_words') then
      update articles set status = 'rejected' where id = r.id;
      perform maester_letter(r.author_id, 'لم يُنشر مقالك «' || r.title || '»، لأنه أقل من ' || gs('publish_min_words')::int || ' كلمة.');
      continue;
    end if;
    update articles set status = 'approved', approved_at = now(), reward_stars = k * 10 + case when r.topic_id is not null and k > 0 then gs('topic_reward') else 0 end,
      influence_total = greatest(0, k - 2),
      prop_res = case when r.topic_id is not null then jsonb_build_object('wood', k * 4, 'iron', k * 2, 'grain', k * 4, 'horses', case when k >= 10 then 2 else 0 end)
                      else jsonb_build_object('wood', k * 2, 'iron', k, 'grain', k * 2, 'horses', case when k >= 10 then 1 else 0 end) end
      where id = r.id returning * into r;
    perform publish_rewards(r);
    insert into news (body, kind) select p.username || case when p.gender = 'f' then ' نشرت' else ' نشر' end || ' مقالاً جديداً: «' || r.title || '»', 'article' from profiles p where p.id = r.author_id;
  end loop;
end $$;
select 'تم' as "النشر التلقائي";
