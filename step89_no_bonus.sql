-- المقال المعتمد بمكافأة مخصّصة لا يكسب شيئاً من الإعجابات والقراءات (لا يعلم بذلك إلا المايستر)
alter table articles add column if not exists no_bonus boolean not null default false;

CREATE OR REPLACE FUNCTION public.likes_after_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles; reader profiles; author profiles; recent int; cnt int;
begin
  select * into a from articles where id = new.article_id for update;
  if a.status <> 'approved' or a.word_count < gs('min_words') or a.no_bonus then return new; end if;
  select * into reader from profiles where id = new.user_id;
  if reader.is_admin then return new; end if;
  if not is_writer(reader.id) then return new; end if;  -- إعجاب المايستر تكريم بلا مكافأة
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
  perform inf_tag('like', a.title);
  perform inf_tag('like', a.title);
  update profiles set treasury_stars = treasury_stars + gs('like_reward'), influence = influence + gs('like_influence') where id = a.author_id;

  insert into player_resources (user_id) values (a.author_id) on conflict (user_id) do nothing;
  update player_resources set like_counter = like_counter + 1 where user_id = a.author_id returning like_counter into cnt;
  if cnt % 5 = 0 then perform add_resources(a.author_id, 0, 1, 1, 0); end if;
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
  if a.word_count < gs('min_words') or a.no_bonus then return; end if;
  if not is_writer(reader.id) then return; end if;
  if reader.is_admin or reader.family_code is not distinct from author.family_code or a.rewarded_views >= gs('max_rewarded_reads') then return; end if;
  update article_views set rewarded = true where article_id = p_article and user_id = auth.uid();
  update articles set rewarded_views = rewarded_views + 1, like_reward_stars = like_reward_stars + gs('read_reward'),
                      influence_total = influence_total + 1 where id = p_article;
  perform inf_tag('read', a.title);
  perform inf_tag('read', a.title);
  update profiles set treasury_stars = treasury_stars + gs('read_reward'), influence = influence + 1 where id = a.author_id;
end $function$;

drop function if exists admin_approve_article(bigint, bigint, int, jsonb);
CREATE OR REPLACE FUNCTION public.admin_approve_article(p_id bigint, p_stars bigint, p_inf integer, p_res jsonb, p_custom boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles; who profiles; st bigint := greatest(0, coalesce(p_stars, 0)); inf int := greatest(0, coalesce(p_inf, 0));
        w int := greatest(0, coalesce((p_res->>'wood')::int, 0)); i int := greatest(0, coalesce((p_res->>'iron')::int, 0));
        g int := greatest(0, coalesce((p_res->>'grain')::int, 0)); h int := greatest(0, coalesce((p_res->>'horses')::int, 0)); m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'pending' then raise exception 'المقال غير موجود أو اعتُمد من قبل'; end if;
  update articles set status = 'approved', approved_at = now(), reward_stars = st, influence_total = inf, no_bonus = coalesce(p_custom, false),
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
end $function$;
grant execute on function admin_approve_article(bigint, bigint, int, jsonb, boolean) to authenticated;
select 'تم' as "المكافأة المخصّصة";
