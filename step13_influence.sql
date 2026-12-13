-- الخطوة 13: نظام النفوذ والمكافآت الجديد (مخفي عن اللاعبين)
-- العملات بالنجوم: 1 أيل = 7 ، 1 قمر = 49 ، 1 تنين ذهبي = 1470

alter table profiles add column if not exists influence bigint not null default 0;
alter table articles add column if not exists topic_id bigint;
alter table articles add column if not exists influence_total bigint not null default 0;
alter table articles add column if not exists view_count int not null default 0;
alter table articles add column if not exists rewarded_likes int not null default 0;
alter table articles add column if not exists rewarded_views int not null default 0;
alter table likes add column if not exists rewarded boolean not null default false;

-- موضوع الأسبوع
create table if not exists weekly_topics (
  id bigserial primary key,
  title text not null,
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null default now() + interval '7 days'
);
alter table weekly_topics enable row level security;
drop policy if exists "topics readable" on weekly_topics;
create policy "topics readable" on weekly_topics for select using (true);
grant select on weekly_topics to anon, authenticated;
do $$ begin
  alter table articles add constraint articles_topic_fk foreign key (topic_id) references weekly_topics(id) on delete set null;
exception when duplicate_object then null; end $$;

create or replace function current_topic() returns weekly_topics
language sql security definer stable set search_path = public as $$
  select * from weekly_topics where now() between starts_at and ends_at order by starts_at desc limit 1
$$;
grant execute on function current_topic() to anon, authenticated;

create or replace function set_weekly_topic(p_title text) returns bigint
language plpgsql security definer set search_path = public as $$
declare nid bigint;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  p_title := trim(p_title);
  if char_length(p_title) < 3 or char_length(p_title) > 200 then raise exception 'الموضوع من 3 إلى 200 حرف'; end if;
  update weekly_topics set ends_at = now() where ends_at > now();
  insert into weekly_topics (title) values (p_title) returning id into nid;
  return nid;
end $$;
grant execute on function set_weekly_topic(text) to authenticated;

-- كتابة المقال: نشر فوري، مكافأة ثابتة، مضاعفة لموضوع الأسبوع
create or replace function articles_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare words text[]; n int; uniq int; r bigint := 0; inf bigint := 0; today_count int; t weekly_topics;
begin
  if (select count(*) from articles where author_id = auth.uid() and created_at > now() - interval '1 day') >= 5 then
    raise exception 'وصلت إلى الحد اليومي: 5 مقالات في اليوم';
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

  if n >= 150 and uniq >= n * 0.4 and today_count < 2 then
    if new.topic_id is not null then r := 98; inf := 20; else r := 49; inf := 10; end if;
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
end $$;

create or replace function articles_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.reward_stars > 0 or new.influence_total > 0 then
    update profiles set treasury_stars = treasury_stars + new.reward_stars,
                        influence = influence + new.influence_total
    where id = new.author_id;
  end if;
  return new;
end $$;

-- الإعجاب: 1 أيل + 3 نفوذ، لا يُحسب من العائلة، 10 لكل مقال، 3 للقارئ نفسه مع الكاتب نفسه أسبوعياً
create or replace function likes_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare a articles; reader profiles; author profiles; recent int;
begin
  select * into a from articles where id = new.article_id for update;
  if a.status <> 'approved' then return new; end if;
  select * into reader from profiles where id = new.user_id;
  select * into author from profiles where id = a.author_id;
  if reader.family_code is not distinct from author.family_code then return new; end if;
  if a.rewarded_likes >= 10 then return new; end if;
  select count(*) into recent from likes l join articles x on x.id = l.article_id
   where l.user_id = new.user_id and x.author_id = a.author_id and l.rewarded
     and l.created_at > now() - interval '7 days';
  if recent >= 3 then return new; end if;

  update likes set rewarded = true where article_id = new.article_id and user_id = new.user_id;
  update articles set rewarded_likes = rewarded_likes + 1, like_reward_stars = like_reward_stars + 7,
                      influence_total = influence_total + 3 where id = a.id;
  update profiles set treasury_stars = treasury_stars + 7, influence = influence + 3 where id = a.author_id;
  return new;
end $$;

-- المشاهدات: تبدأ عند فتح المقال، وتُحتسب بعد 30 ثانية
create table if not exists article_views (
  article_id bigint references articles(id) on delete cascade,
  user_id uuid references profiles(id) on delete cascade,
  started_at timestamptz not null default now(),
  completed boolean not null default false,
  rewarded boolean not null default false,
  primary key (article_id, user_id)
);
alter table article_views enable row level security;   -- لا أحد يقرأها مباشرة

create or replace function start_view(p_article bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return; end if;
  insert into article_views (article_id, user_id) values (p_article, auth.uid())
  on conflict (article_id, user_id) do update set started_at = now() where not article_views.completed;
end $$;

create or replace function finish_view(p_article bigint) returns void
language plpgsql security definer set search_path = public as $$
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
  if reader.is_admin or reader.family_code is not distinct from author.family_code or a.rewarded_views >= 50 then return; end if;
  update article_views set rewarded = true where article_id = p_article and user_id = auth.uid();
  update articles set rewarded_views = rewarded_views + 1, like_reward_stars = like_reward_stars + 1,
                      influence_total = influence_total + 1 where id = p_article;
  update profiles set treasury_stars = treasury_stars + 1, influence = influence + 1 where id = a.author_id;
end $$;
grant execute on function start_view(bigint), finish_view(bigint) to authenticated;

-- أفضل مقال: 2 تنين ذهبي + 100 نفوذ
create or replace function award_best_article(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a articles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' or a.best_award then raise exception 'لا يمكن منح الجائزة لهذا المقال'; end if;
  update articles set best_award = true, influence_total = influence_total + 100 where id = p_id;
  update profiles set treasury_stars = treasury_stars + 2940, influence = influence + 100 where id = a.author_id;
end $$;

-- حذف مقال مخالف: يسترجع العملات والنفوذ
create or replace function remove_article(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a articles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  update profiles set
    treasury_stars = greatest(0, treasury_stars - a.reward_stars - a.like_reward_stars - case when a.best_award then 2940 else 0 end),
    influence = greatest(0, influence - a.influence_total)
  where id = a.author_id;
  update articles set status = 'rejected' where id = p_id;
end $$;

-- ما يراه اللاعبون من المقالات (بدون أي قيم مكافآت)
revoke select on articles from anon, authenticated;
grant select (id, author_id, title, body, word_count, status, created_at, approved_at, best_award, topic_id, view_count)
  on articles to anon, authenticated;

-- الترتيب حسب النفوذ: اللاعبون يرون الاسم والعائلة واللقب فقط، والمايستر يرى النفوذ والرمزية
drop function if exists writers_leaderboard();
create or replace function writers_leaderboard() returns table(
  id uuid, rank int, username text, family text, login_code text, influence bigint, title text)
language sql security definer stable set search_path = public as $$
  with ranked as (
    select p.id, p.username, p.gender, p.login_code, p.influence, f.name_ar as family,
           (row_number() over (order by p.influence desc, p.created_at))::int as rk
    from profiles p left join families f on f.code = p.family_code
    where not p.is_admin
  )
  select ranked.id, rk, username, family,
         case when is_admin() then login_code end,
         case when is_admin() then ranked.influence end,
         case when ranked.influence > 0 then
           (select case when ranked.gender = 'f' then t.title_f else t.title_m end from titles t where t.rank = rk) end
  from ranked order by rk
$$;
grant execute on function writers_leaderboard() to anon, authenticated;

-- قائمة اللاعبين للمايستر: النفوذ بدل الكلمات
drop function if exists admin_players();
create or replace function admin_players() returns table(
  id uuid, username text, gender text, family text, region text, login_code text,
  articles int, influence bigint, treasury_stars bigint, created_at timestamptz)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    select p.id, p.username, p.gender, f.name_ar, f.region, p.login_code,
           (select count(*)::int from articles a where a.author_id = p.id and a.status = 'approved'),
           p.influence, p.treasury_stars, p.created_at
    from profiles p left join families f on f.code = p.family_code
    where not p.is_admin
    order by p.created_at desc;
end $$;
grant execute on function admin_players() to authenticated;

-- ملف اللاعب الخاص بدون النفوذ
create or replace function my_profile() returns json
language sql security definer stable set search_path = public as $$
  select (to_jsonb(p) - 'influence')::json from profiles p where p.id = auth.uid()
$$;
