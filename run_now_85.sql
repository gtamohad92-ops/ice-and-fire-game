-- مراجعة المقالات: مقال اللاعب لا يُنشر إلا بعد اعتماد المايستر، ويحدد المايستر المكافأة
alter table articles add column if not exists prop_res jsonb;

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
  select count(*) into today_count from articles
   where author_id = auth.uid() and reward_stars > 0 and created_at > now() - interval '1 day';

  if n >= gs('min_words') and uniq >= n * 0.4 and today_count < gs('articles_rewarded_per_day') then
    inf := case when n >= gs('words_long') then gs('influence_long') when n >= gs('words_mid') then gs('influence_mid') else gs('article_influence') end;
    r := case when n >= gs('words_long') then gs('reward_long') when n >= gs('words_mid') then gs('reward_mid') else gs('article_reward') end;
    if new.topic_id is not null then r := r + gs('topic_reward'); inf := inf + greatest(0, gs('topic_influence') - gs('article_influence')); end if;
    k := case when new.topic_id is not null then 2 else 1 end;
    res := case when n >= gs('words_long') then jsonb_build_object('wood', 8*k, 'iron', 5*k, 'grain', 8*k, 'horses', 1*k)
                when n >= gs('words_mid') then jsonb_build_object('wood', 5*k, 'iron', 3*k, 'grain', 5*k, 'horses', 0)
                else jsonb_build_object('wood', 3*k, 'iron', 2*k, 'grain', 3*k, 'horses', 0) end;
  end if;

  new.word_count := n;
  new.status := case when is_admin() then 'approved' else 'pending' end;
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

create or replace function articles_after_insert() returns trigger
language plpgsql security definer set search_path = public as $function$
declare k int := case when new.topic_id is not null then 2 else 1 end;
begin
  if new.status <> 'approved' then return new; end if;
  perform inf_tag(case when new.topic_id is not null then 'topic' else 'article' end, new.title);
  if new.reward_stars > 0 or new.influence_total > 0 then
    update profiles set treasury_stars = treasury_stars + new.reward_stars, influence = influence + new.influence_total where id = new.author_id;
  end if;
  if new.reward_stars > 0 then
    if new.word_count >= gs('words_long') then perform add_resources(new.author_id, 8 * k, 5 * k, 8 * k, 1 * k);
    elsif new.word_count >= gs('words_mid') then perform add_resources(new.author_id, 5 * k, 3 * k, 5 * k, 0);
    else perform add_resources(new.author_id, 3 * k, 2 * k, 3 * k, 0); end if;
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.news_on_article()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare who profiles;
begin
  if new.status <> 'approved' then return new; end if;
  select * into who from profiles where id = new.author_id;
  insert into news (body, kind) values (who.username || case when who.gender = 'f' then ' نشرت' else ' نشر' end || ' مقالاً جديداً: «' || new.title || '»', 'article');
  return new;
end $function$;


create or replace function admin_approve_article(p_id bigint, p_stars bigint, p_inf int, p_res jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare a articles; who profiles; st bigint := greatest(0, coalesce(p_stars, 0)); inf int := greatest(0, coalesce(p_inf, 0));
        w int := greatest(0, coalesce((p_res->>'wood')::int, 0)); i int := greatest(0, coalesce((p_res->>'iron')::int, 0));
        g int := greatest(0, coalesce((p_res->>'grain')::int, 0)); h int := greatest(0, coalesce((p_res->>'horses')::int, 0)); m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'pending' then raise exception 'المقال غير موجود أو اعتُمد من قبل'; end if;
  update articles set status = 'approved', approved_at = now(), reward_stars = st, influence_total = inf,
    prop_res = jsonb_build_object('wood', w, 'iron', i, 'grain', g, 'horses', h) where id = a.id;
  perform inf_tag(case when a.topic_id is not null then 'topic' else 'article' end, a.title);
  perform gift_apply(a.author_id, st, w, i, g, h, '{}'::jsonb, inf);
  select * into who from profiles where id = a.author_id;
  insert into news (body, kind) values (who.username || case when who.gender = 'f' then ' نشرت' else ' نشر' end || ' مقالاً جديداً: «' || a.title || '»', 'article');
  if m is not null then insert into likes (article_id, user_id) values (a.id, m) on conflict do nothing; end if;
  if st + w + i + g + h + inf > 0 then
    insert into direct_messages (from_id, to_id, body) values (m, a.author_id, '§gift:' || jsonb_build_object('maester', true, 'stars', st, 'wood', w, 'iron', i, 'grain', g, 'horses', h, 'units', '{}'::jsonb, 'inf', inf,
      'note', 'اعتُمد مقال' || case when who.gender = 'f' then 'كِ' else 'ك' end || ' «' || a.title || '» ونُشر في صفحة المقالات، وهذه مكافأته.')::text);
  else
    perform maester_letter(a.author_id, case when who.gender = 'f' then 'سيدتي' else 'سيدي' end || '، اعتُمد مقال' || case when who.gender = 'f' then 'كِ' else 'ك' end || ' «' || a.title || '» ونُشر في صفحة المقالات.');
  end if;
end $$;
grant execute on function admin_approve_article(bigint, bigint, int, jsonb) to authenticated;

drop function if exists admin_new_articles();
create or replace function admin_new_articles()
returns table(id bigint, title text, category text, at timestamptz, words int, author_id uuid, author text, family_code text, status text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select a.id, a.title, a.category, coalesce(a.approved_at, a.created_at), a.word_count, a.author_id, p.username, p.family_code, a.status
    from articles a join profiles p on p.id = a.author_id
    where not p.is_admin and (a.status = 'pending' or (a.status = 'approved' and not exists (select 1 from maester_read r where r.article_id = a.id)))
    order by (a.status = 'pending') desc, coalesce(a.approved_at, a.created_at) desc limit 300;
end $$;
grant execute on function admin_new_articles() to authenticated;

create or replace function admin_new_articles_count() returns int
language sql stable security definer set search_path = public as $$
  select case when is_admin() then (select count(*)::int from articles a join profiles p on p.id = a.author_id
    where not p.is_admin and (a.status = 'pending' or (a.status = 'approved' and not exists (select 1 from maester_read r where r.article_id = a.id)))) else 0 end $$;

create or replace function admin_pending_count() returns int
language sql stable security definer set search_path = public as $$
  select case when is_admin() then (select count(*)::int from articles where status = 'pending') else 0 end $$;
grant execute on function admin_pending_count() to authenticated;
select 'تم' as "مراجعة المقالات";
