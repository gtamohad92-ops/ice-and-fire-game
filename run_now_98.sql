-- زيادة مكافأة موضوع الأسبوع
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('topic_res_mult', 3, 'مضاعف موارد مقال موضوع الأسبوع', 'articles', 30, 1, 10)
on conflict (key) do nothing;
update game_settings set value = 98 where key = 'topic_reward';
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
    k := case when new.topic_id is not null then gs('topic_res_mult')::int else 1 end;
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
select 'تم' as "مكافأة موضوع الأسبوع";
