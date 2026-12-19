-- عدالة نفوذ المقالات: المقال القصير لا يجمع شيئاً، ونفوذ النشر يزيد مع الطول
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('words_mid', 600, 'كلمات المقال المتوسط', 'articles', 51, 1, 100000),
 ('influence_mid', 8, 'نفوذ المقال المتوسط', 'articles', 52, 0, 1000),
 ('words_long', 1000, 'كلمات المقال الطويل', 'articles', 53, 1, 100000),
 ('influence_long', 12, 'نفوذ المقال الطويل', 'articles', 54, 0, 1000)
on conflict (key) do nothing;
update game_settings set label = 'نفوذ المقال (من الحد الأدنى للكلمات)' where key = 'article_influence';

CREATE OR REPLACE FUNCTION public.articles_before_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare words text[]; n int; uniq int; r bigint := 0; inf bigint := 0; today_count int; t weekly_topics;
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
    if new.topic_id is not null then r := gs('topic_reward'); inf := inf + greatest(0, gs('topic_influence') - gs('article_influence')); else r := gs('article_reward'); end if;
  end if;

  new.word_count := n;
  new.status := 'approved';
  new.reward_stars := r;
  new.influence_total := inf;
  new.like_reward_stars := 0;
  new.rewarded_likes := 0;
  new.rewarded_views := 0;
  new.view_count := 0;
  new.best_award := false;
  new.created_at := now();
  new.approved_at := now();
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.finish_view(p_article bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v article_views; a articles; reader profiles; author profiles;
begin
  if auth.uid() is null then return; end if;
  select * into v from article_views where article_id = p_article and user_id = auth.uid() for update;
  if not found or v.completed or v.started_at > now() - interval '30 seconds' then return; end if;
  select * into a from articles where id = p_article for update;
  if not found or a.status <> 'approved' or a.author_id = auth.uid() then return; end if;
  update article_views set completed = true where article_id = p_article and user_id = auth.uid();
  update articles set view_count = view_count + 1 where id = p_article;

  select * into reader from profiles where id = auth.uid();
  select * into author from profiles where id = a.author_id;
  if a.word_count < gs('min_words') then return; end if;
  if reader.is_admin or reader.family_code is not distinct from author.family_code or a.rewarded_views >= gs('max_rewarded_reads') then return; end if;
  update article_views set rewarded = true where article_id = p_article and user_id = auth.uid();
  update articles set rewarded_views = rewarded_views + 1, like_reward_stars = like_reward_stars + gs('read_reward'),
                      influence_total = influence_total + 1 where id = p_article;
  update profiles set treasury_stars = treasury_stars + gs('read_reward'), influence = influence + 1 where id = a.author_id;
end $function$;

CREATE OR REPLACE FUNCTION public.likes_after_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles; reader profiles; author profiles; recent int; cnt int;
begin
  select * into a from articles where id = new.article_id for update;
  if a.status <> 'approved' or a.word_count < gs('min_words') then return new; end if;
  select * into reader from profiles where id = new.user_id;
  if reader.is_admin then return new; end if;  -- إعجاب المايستر تكريم بلا مكافأة
  select * into author from profiles where id = a.author_id;
  if reader.family_code is not distinct from author.family_code then return new; end if;
  if a.rewarded_likes >= gs('max_rewarded_likes') then return new; end if;
  select count(*) into recent from likes l join articles x on x.id = l.article_id
   where l.user_id = new.user_id and x.author_id = a.author_id and l.rewarded
     and l.created_at > now() - interval '7 days';
  if recent >= 3 then return new; end if;

  update likes set rewarded = true where article_id = new.article_id and user_id = new.user_id;
  update articles set rewarded_likes = rewarded_likes + 1, like_reward_stars = like_reward_stars + gs('like_reward'),
                      influence_total = influence_total + gs('like_influence') where id = a.id;
  update profiles set treasury_stars = treasury_stars + gs('like_reward'), influence = influence + gs('like_influence') where id = a.author_id;

  insert into player_resources (user_id) values (a.author_id) on conflict (user_id) do nothing;
  update player_resources set like_counter = like_counter + 1 where user_id = a.author_id returning like_counter into cnt;
  if cnt % 5 = 0 then perform add_resources(a.author_id, 0, 1, 1, 0); end if;
  return new;
end $function$;

select 'تم' as "عدالة نفوذ المقالات";
