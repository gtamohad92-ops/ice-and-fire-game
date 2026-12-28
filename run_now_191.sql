-- اعتماد المقال بلا مكافأة: يبقى منشوراً، وتُسحب مكافآته كلها بصمت، ولا يكسب بعدها شيئاً
alter table articles add column if not exists stripped_at timestamptz;
alter table articles add column if not exists stripped jsonb;

create or replace function admin_strip_article(p_id bigint) returns json
language plpgsql security definer set search_path = public as $$
declare a articles; p profiles; r player_resources; st bigint; inf bigint; w int; i int; gr int; h int; d jsonb;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير منشور'; end if;
  if a.stripped_at is not null then raise exception 'سُحبت مكافأة هذا المقال من قبل'; end if;
  select * into p from profiles where id = a.author_id for update;
  select * into r from player_resources where user_id = a.author_id for update;
  st := least(coalesce(p.treasury_stars, 0), coalesce(a.reward_stars, 0) + coalesce(a.like_reward_stars, 0) + coalesce(a.rewarded_comments, 0) * gs('comment_reward')::bigint);
  inf := least(coalesce(p.influence, 0), coalesce(a.influence_total, 0));
  w := least(coalesce(r.wood, 0), coalesce((a.prop_res->>'wood')::int, 0)); i := least(coalesce(r.iron, 0), coalesce((a.prop_res->>'iron')::int, 0));
  gr := least(coalesce(r.grain, 0), coalesce((a.prop_res->>'grain')::int, 0)); h := least(coalesce(r.horses, 0), coalesce((a.prop_res->>'horses')::int, 0));
  perform inf_tag('stripped', a.title);
  update profiles set treasury_stars = treasury_stars - st, influence = influence - inf where id = a.author_id;
  update player_resources set wood = wood - w, iron = iron - i, grain = grain - gr, horses = horses - h where user_id = a.author_id;
  d := jsonb_build_object('name', p.username, 'coins', st, 'influence', inf, 'wood', w, 'iron', i, 'grain', gr, 'horses', h);
  update articles set no_bonus = true, stripped_at = now(), stripped = d, reward_stars = 0, like_reward_stars = 0, influence_total = 0, prop_res = '{}'::jsonb where id = p_id;
  insert into maester_read (article_id) values (p_id) on conflict do nothing;
  return d;
end $$;
grant execute on function admin_strip_article(bigint) to authenticated;

-- المقالات المنشورة للمايستر: مع وسم «بلا مكافأة»
drop function if exists admin_published(int);
create or replace function admin_published(p_days int default 7) returns table (id bigint, title text, author_id uuid, author text, family_code text, category text, word_count int,
  approved_at timestamptz, view_count int, likes bigint, comments bigint, reward_stars bigint, topic boolean, seen boolean, excerpt text, stripped boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select a.id, a.title, a.author_id, p.username, p.family_code, a.category, a.word_count, a.approved_at, a.view_count,
    (select count(*) from likes l where l.article_id = a.id), (select count(*) from article_comments c where c.article_id = a.id), a.reward_stars,
    a.topic_id is not null, exists (select 1 from maester_read r where r.article_id = a.id), left(a.body, 240), a.stripped_at is not null
  from articles a join profiles p on p.id = a.author_id
  where a.status = 'approved' and a.approved_at > now() - make_interval(days => greatest(1, p_days))
  order by a.approved_at desc limit 500;
end $$;
grant execute on function admin_published(int) to authenticated;

select 'تم' as "اعتماد بلا مكافأة";
