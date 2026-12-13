-- شغّل هذا الملف كاملاً مرة واحدة (النفوذ والمكافآت الجديدة + الرسائل بين اللاعبين)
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

-- الخطوة 14: رسائل بين اللاعبين بطريقة طلب الصداقة

create table if not exists contact_requests (
  id bigserial primary key,
  from_id uuid not null references profiles(id) on delete cascade,
  to_id uuid not null references profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted','declined')),
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  unique (from_id, to_id)
);
create table if not exists direct_messages (
  id bigserial primary key,
  from_id uuid not null references profiles(id) on delete cascade,
  to_id uuid not null references profiles(id) on delete cascade,
  body text not null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists dm_pair on direct_messages (least(from_id, to_id), greatest(from_id, to_id), created_at);

alter table contact_requests enable row level security;
alter table direct_messages enable row level security;
drop policy if exists "own requests" on contact_requests;
create policy "own requests" on contact_requests for select using (auth.uid() in (from_id, to_id));
drop policy if exists "own messages" on direct_messages;
create policy "own messages" on direct_messages for select using (auth.uid() in (from_id, to_id));
grant select on contact_requests, direct_messages to authenticated;

-- البحث عن لاعب لمراسلته
create or replace function search_players(p_q text) returns table(id uuid, username text, family text)
language sql security definer stable set search_path = public as $$
  select p.id, p.username, f.name_ar from profiles p left join families f on f.code = p.family_code
  where not p.is_admin and p.id <> auth.uid() and char_length(trim(p_q)) >= 2
    and (p.username ilike '%' || trim(p_q) || '%' or f.name_ar ilike '%' || trim(p_q) || '%')
  order by p.username limit 20
$$;
grant execute on function search_players(text) to authenticated;

-- حالة التواصل بين لاعبين: open / pending_out / pending_in / blocked / none
create or replace function contact_state(p_a uuid, p_b uuid) returns text
language sql security definer stable set search_path = public as $$
  select case
    when exists (select 1 from contact_requests where status = 'accepted'
                 and ((from_id = p_a and to_id = p_b) or (from_id = p_b and to_id = p_a))) then 'open'
    when exists (select 1 from contact_requests where status = 'declined' and from_id = p_a and to_id = p_b) then 'blocked'
    when exists (select 1 from contact_requests where status = 'pending' and from_id = p_a and to_id = p_b) then 'pending_out'
    when exists (select 1 from contact_requests where status = 'pending' and from_id = p_b and to_id = p_a) then 'pending_in'
    else 'none' end
$$;

-- إرسال رسالة: أول رسالة تصبح طلباً، وبعد القبول تصل مباشرة
create or replace function send_message(p_to uuid, p_body text) returns text
language plpgsql security definer set search_path = public as $$
declare st text; me profiles;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if p_to = auth.uid() then raise exception 'لا يمكنك مراسلة نفسك'; end if;
  if not exists (select 1 from profiles where id = p_to and not is_admin) then raise exception 'اللاعب غير موجود'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 1 or char_length(p_body) > 2000 then raise exception 'الرسالة من 1 إلى 2000 حرف'; end if;
  if (select count(*) from direct_messages where from_id = auth.uid() and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'أرسلت رسائل كثيرة، انتظر قليلاً';
  end if;

  st := contact_state(auth.uid(), p_to);
  if st = 'blocked' then raise exception 'لا يمكنك مراسلة هذا اللاعب'; end if;
  if st = 'pending_out' then raise exception 'طلبك ما زال بانتظار موافقة اللاعب'; end if;
  if st = 'pending_in' then raise exception 'هذا اللاعب أرسل لك طلباً، اقبله أولاً من صندوقك'; end if;
  if st = 'none' then
    insert into contact_requests (from_id, to_id) values (auth.uid(), p_to);
  end if;
  insert into direct_messages (from_id, to_id, body) values (auth.uid(), p_to, p_body);
  return case when st = 'open' then 'sent' else 'requested' end;
end $$;
grant execute on function send_message(uuid, text) to authenticated;

-- قبول أو رفض طلب
create or replace function respond_request(p_id bigint, p_accept boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  update contact_requests set status = case when p_accept then 'accepted' else 'declined' end, responded_at = now()
  where id = p_id and to_id = auth.uid() and status = 'pending';
  if not found then raise exception 'الطلب غير موجود'; end if;
end $$;
grant execute on function respond_request(bigint, boolean) to authenticated;

-- قائمة المحادثات المفتوحة مع آخر رسالة وعدد غير المقروء
create or replace function my_threads() returns table(other_id uuid, other_name text, last_body text, last_at timestamptz, unread int)
language sql security definer stable set search_path = public as $$
  with others as (
    select case when from_id = auth.uid() then to_id else from_id end as oid
    from contact_requests where status = 'accepted' and auth.uid() in (from_id, to_id)
  )
  select o.oid, p.username,
         (select body from direct_messages m where (m.from_id = o.oid and m.to_id = auth.uid()) or (m.from_id = auth.uid() and m.to_id = o.oid) order by created_at desc limit 1),
         (select max(created_at) from direct_messages m where (m.from_id = o.oid and m.to_id = auth.uid()) or (m.from_id = auth.uid() and m.to_id = o.oid)),
         (select count(*)::int from direct_messages m where m.from_id = o.oid and m.to_id = auth.uid() and m.read_at is null)
  from others o join profiles p on p.id = o.oid
  order by 4 desc nulls last
$$;
grant execute on function my_threads() to authenticated;

-- الطلبات الواردة مع أول رسالة
create or replace function my_requests() returns table(id bigint, from_id uuid, from_name text, family text, body text, created_at timestamptz)
language sql security definer stable set search_path = public as $$
  select r.id, r.from_id, p.username, f.name_ar,
         (select body from direct_messages m where m.from_id = r.from_id and m.to_id = auth.uid() order by created_at limit 1),
         r.created_at
  from contact_requests r join profiles p on p.id = r.from_id left join families f on f.code = p.family_code
  where r.to_id = auth.uid() and r.status = 'pending'
  order by r.created_at desc
$$;
grant execute on function my_requests() to authenticated;

create or replace function mark_thread_read(p_other uuid) returns void
language sql security definer set search_path = public as $$
  update direct_messages set read_at = now() where from_id = p_other and to_id = auth.uid() and read_at is null
$$;
grant execute on function mark_thread_read(uuid) to authenticated;

create or replace function thread_state(p_other uuid) returns text
language sql security definer stable set search_path = public as $$ select contact_state(auth.uid(), p_other) $$;
grant execute on function thread_state(uuid) to authenticated;
