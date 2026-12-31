-- الحرس الليلي: يُرسل إليه اللاعب عقوبةً من المايستر الأكبر أو حكماً من الملك، فيخدم على الجدار مدة ثم يعود
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('nw_on', 1, 'الحرس الليلي مفعّل (1 نعم، 0 لا)', 'nightwatch', 1, 0, 1),
  ('nw_max_days', 7, 'أطول مدة يرسل بها المايستر لاعباً إلى الحرس (أيام)', 'nightwatch', 2, 1, 60),
  ('nw_king_days', 3, 'مدة حكم الملك بالحرس الليلي (أيام)', 'nightwatch', 3, 1, 30),
  ('nw_king_every_days', 7, 'يحكم الملك بالحرس على لاعب واحد كل كم يوماً', 'nightwatch', 4, 1, 60),
  ('nw_article_pct', 50, 'ما يبقى من مكافأة مقالاته وإعجاباتها وردودها وقراءاتها وهو في الحرس (%)', 'nightwatch', 5, 0, 100),
  ('nw_guard_hours', 4, 'الحراسة: مدة النوبة (ساعات)', 'nightwatch', 10, 1, 24),
  ('nw_guard_stars', 49, 'الحراسة: المكافأة (نجوم)', 'nightwatch', 11, 0, 100000),
  ('nw_guard_sight_pct', 10, 'الحراسة: فرصة أن يرى شيئاً خلف الجدار فتتضاعف مكافأته (%)', 'nightwatch', 12, 0, 100),
  ('nw_short_hours', 3, 'الاستطلاع القصير: المدة (ساعات)', 'nightwatch', 20, 1, 48),
  ('nw_short_loot_pct', 45, 'الاستطلاع القصير: فرصة الغنيمة (%)', 'nightwatch', 21, 0, 100),
  ('nw_short_rare_pct', 5, 'الاستطلاع القصير: فرصة الكنز النادر (%)', 'nightwatch', 22, 0, 100),
  ('nw_short_wound_pct', 15, 'الاستطلاع القصير: فرصة الجرح (%)', 'nightwatch', 23, 0, 100),
  ('nw_short_stars', 98, 'الاستطلاع القصير: نجوم الغنيمة', 'nightwatch', 24, 0, 100000),
  ('nw_short_res', 20, 'الاستطلاع القصير: خشب وحبوب الغنيمة (لكل منهما)', 'nightwatch', 25, 0, 100000),
  ('nw_long_hours', 8, 'الاستطلاع الطويل: المدة (ساعات)', 'nightwatch', 30, 1, 48),
  ('nw_long_loot_pct', 50, 'الاستطلاع الطويل: فرصة الغنيمة (%)', 'nightwatch', 31, 0, 100),
  ('nw_long_rare_pct', 10, 'الاستطلاع الطويل: فرصة الكنز النادر (%)', 'nightwatch', 32, 0, 100),
  ('nw_long_wound_pct', 20, 'الاستطلاع الطويل: فرصة الجرح (%)', 'nightwatch', 33, 0, 100),
  ('nw_long_stars', 245, 'الاستطلاع الطويل: نجوم الغنيمة', 'nightwatch', 34, 0, 100000),
  ('nw_long_res', 50, 'الاستطلاع الطويل: خشب وحبوب الغنيمة (لكل منهما)', 'nightwatch', 35, 0, 100000),
  ('nw_rare_mult', 3, 'الكنز النادر: كم ضعفاً من الغنيمة', 'nightwatch', 40, 1, 20)
on conflict (key) do nothing;

create table if not exists nw_terms (
  id bigserial primary key,
  user_id uuid not null references profiles(id) on delete cascade,
  by_kind text not null check (by_kind in ('maester', 'king')),
  by_id uuid, by_name text, reason text, days int not null,
  started_at timestamptz not null default now(), ends_at timestamptz not null,
  status text not null default 'active' check (status in ('active', 'done', 'released')),
  ended_at timestamptz, wounded boolean not null default false, blocked_day date, brother boolean not null default false);
create index if not exists nw_terms_u on nw_terms (user_id, id desc);
create index if not exists nw_terms_s on nw_terms (status, ends_at);
create table if not exists nw_tasks (
  id bigserial primary key,
  term_id bigint not null references nw_terms(id) on delete cascade,
  user_id uuid not null references profiles(id) on delete cascade,
  kind text not null check (kind in ('guard', 'short', 'long')),
  day date not null, started_at timestamptz not null default now(), ends_at timestamptz not null,
  status text not null default 'running' check (status in ('running', 'done')),
  result text, stars bigint not null default 0, wood int not null default 0, grain int not null default 0, resolved_at timestamptz);
create index if not exists nw_tasks_t on nw_tasks (term_id, id desc);
create index if not exists nw_tasks_s on nw_tasks (status, ends_at);
alter table nw_terms enable row level security; alter table nw_tasks enable row level security;
revoke all on nw_terms from anon, authenticated; revoke all on nw_tasks from anon, authenticated;

create or replace function ar_count(n int, one text, two text, few text, many text) returns text language sql immutable as $$
  select case when n = 1 then one when n = 2 then two when n % 100 between 3 and 10 then n || ' ' || few else n || ' ' || many end $$;

create or replace function nw_term(p_user uuid) returns nw_terms language sql stable security definer set search_path = public as $$
  select * from nw_terms where user_id = p_user and status = 'active' and ends_at > now() order by id desc limit 1 $$;
create or replace function nw_in(p_user uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from nw_terms where user_id = p_user and status = 'active' and ends_at > now()) $$;

-- الإرسال
create or replace function nw_send(p_user uuid, p_days int, p_reason text, p_by_kind text, p_by uuid) returns bigint
language plpgsql security definer set search_path = public as $$
declare t profiles; nid bigint; e timestamptz; bn text;
begin
  select * into t from profiles where id = p_user for update;
  if not found or t.is_admin then raise exception 'لا يُرسل هذا اللاعب إلى الحرس'; end if;
  if nw_in(p_user) then raise exception '% في الحرس الليلي بالفعل', t.username; end if;
  select username into bn from profiles where id = p_by;
  e := now() + make_interval(days => p_days);
  insert into nw_terms (user_id, by_kind, by_id, by_name, reason, days, ends_at)
    values (p_user, p_by_kind, p_by, case when p_by_kind = 'maester' then 'المايستر الأكبر' else bn end, nullif(trim(coalesce(p_reason, '')), ''), p_days, e)
    returning id into nid;
  perform maester_letter(p_user, '§nw:' || json_build_object('k', 'sent', 'by', p_by_kind, 'by_name', case when p_by_kind = 'maester' then 'المايستر الأكبر' else bn end,
    'days', p_days, 'reason', nullif(trim(coalesce(p_reason, '')), ''), 'ends_at', e, 'pct', gs('nw_article_pct'))::text);
  begin perform refresh_region_lords(); exception when others then null; end;
  return nid;
end $$;

create or replace function admin_nw_send(p_user uuid, p_days int, p_reason text) returns bigint language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if coalesce(p_days, 0) < 1 or p_days > gs('nw_max_days') then raise exception 'المدة من يوم إلى % أيام', gs('nw_max_days')::int; end if;
  return nw_send(p_user, p_days, p_reason, 'maester', auth.uid());
end $$;

-- حكم الملك: مرسوم يُعلن في المراسيم
alter table royal_decrees drop constraint if exists royal_decrees_kind_check;
alter table royal_decrees add constraint royal_decrees_kind_check
  check (kind in ('speech','truce','gift','topic','honor','market','amnesty','support','quiet','muster','feast','watch'));
create or replace function decree_label(p_kind text) returns text language sql immutable as $$
  select case p_kind when 'speech' then 'خطاب ملكي' when 'gift' then 'عطية الملك' when 'truce' then 'سلام الملك' when 'topic' then 'موضوع الملك'
    when 'honor' then 'تكريم كاتب' when 'market' then 'يوم السوق' when 'amnesty' then 'عفو عام' when 'support' then 'نصرة مملكة'
    when 'quiet' then 'يوم الهدوء' when 'muster' then 'التعبئة' when 'feast' then 'وليمة الملك' when 'watch' then 'حكم الحرس الليلي' else p_kind end $$;

create or replace function king_nw_info() returns json language plpgsql stable security definer set search_path = public as $$
declare l timestamptz;
begin
  if king_id() is distinct from auth.uid() then return null; end if;
  select max(started_at) into l from nw_terms where by_kind = 'king';
  return json_build_object('days', gs('nw_king_days'), 'every', gs('nw_king_every_days'),
    'next_at', case when l + make_interval(days => gs('nw_king_every_days')::int) > now() then l + make_interval(days => gs('nw_king_every_days')::int) end);
end $$;

create or replace function king_nw_send(p_user uuid, p_reason text) returns void language plpgsql security definer set search_path = public as $$
declare k profiles; t profiles; l timestamptz; did bigint; kt text; b text; line text;
begin
  perform assert_open(true);
  if gs('nw_on') <> 1 then raise exception 'الحرس الليلي متوقف الآن'; end if;
  select * into k from profiles where id = auth.uid();
  if king_id() is distinct from k.id then raise exception 'الحكم بالحرس الليلي للملك وحده'; end if;
  if p_user = k.id then raise exception 'لا يحكم الملك على نفسه'; end if;
  select * into t from profiles where id = p_user;
  if not found or t.is_admin or t.banned then raise exception 'لا يُرسل هذا اللاعب إلى الحرس'; end if;
  select max(started_at) into l from nw_terms where by_kind = 'king';
  if l + make_interval(days => gs('nw_king_every_days')::int) > now() then
    raise exception 'حكمك التالي بالحرس الليلي بعد %', case when l + make_interval(days => gs('nw_king_every_days')::int) - now() > interval '24 hours'
      then ar_count(ceil(extract(epoch from (l + make_interval(days => gs('nw_king_every_days')::int) - now())) / 86400)::int, 'يوم', 'يومين', 'أيام', 'يوماً')
      else wait_txt(l + make_interval(days => gs('nw_king_every_days')::int)) end; end if;
  if char_length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'اكتب سبب الحكم'; end if;
  perform nw_send(p_user, gs('nw_king_days')::int, p_reason, 'king', k.id);
  kt := case when k.gender = 'f' then 'الملكة ' else 'الملك ' end || k.username;
  b := trim(p_reason);
  line := case when k.gender = 'f' then 'حكمت ' else 'حكم ' end || kt || ' على ' || t.username || ' بالخدمة في الحرس الليلي على الجدار ' || ar_count(gs('nw_king_days')::int, 'يوماً واحداً', 'يومين', 'أيام', 'يوماً') || '.';
  insert into royal_decrees (king_id, king_name, kind, body, target, council_size, votes_until, status, starts_at, ends_at)
    values (k.id, k.username, 'watch', b, p_user, 0, now(), 'done', now(), now()) returning id into did;
  insert into messages (title, body, sender) values ('مرسوم ملكي', '§decree:' || did || chr(10) || b || chr(10) || '§order:' || line, 'king');
end $$;

-- الإعادة قبل انتهاء المدة
create or replace function admin_nw_release(p_term bigint) returns void language plpgsql security definer set search_path = public as $$
declare t nw_terms;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update nw_terms set status = 'released', ended_at = now() where id = p_term and status = 'active' returning * into t;
  if t.id is null then raise exception 'هذه الخدمة غير قائمة'; end if;
  update nw_tasks set status = 'done', result = 'cancelled', resolved_at = now() where term_id = t.id and status = 'running';
  perform maester_letter(t.user_id, '§nw:' || json_build_object('k', 'return', 'early', true, 'brother', false)::text);
  begin perform refresh_region_lords(); exception when others then null; end;
end $$;

-- حسم المهام
create or replace function nw_resolve(p_user uuid default null) returns void language plpgsql security definer set search_path = public as $$
declare x nw_tasks; r numeric; res text; st bigint := 0; w int := 0; g int := 0; v text; m int;
begin
  for x in select * from nw_tasks where status = 'running' and ends_at <= now() and (p_user is null or user_id = p_user) order by id for update skip locked loop
    st := 0; w := 0; g := 0; r := random() * 100;
    if x.kind = 'guard' then
      st := gs('nw_guard_stars')::bigint;
      if r < gs('nw_guard_sight_pct') then res := case when random() < 0.5 then 'sight_free' else 'sight_others' end; st := st * 2; else res := 'calm'; end if;
    else
      v := x.kind;
      if r < gs('nw_' || v || '_rare_pct') then res := 'rare';
      elsif r < gs('nw_' || v || '_rare_pct') + gs('nw_' || v || '_loot_pct') then res := 'loot';
      elsif r < gs('nw_' || v || '_rare_pct') + gs('nw_' || v || '_loot_pct') + gs('nw_' || v || '_wound_pct') then res := 'wounded';
      else res := 'empty'; end if;
      if res in ('loot', 'rare') then
        m := case when res = 'rare' then gs('nw_rare_mult')::int else 1 end;
        st := gs('nw_' || v || '_stars')::bigint * m; w := gs('nw_' || v || '_res')::int * m; g := w;
      end if;
    end if;
    if st > 0 then update profiles set treasury_stars = treasury_stars + st where id = x.user_id; end if;
    if w > 0 or g > 0 then perform add_resources(x.user_id, w, 0, g, 0); end if;
    if res = 'wounded' then update nw_terms set wounded = true, blocked_day = muscat_today() + 1 where id = x.term_id; end if;
    update nw_tasks set status = 'done', result = res, stars = st, wood = w, grain = g, resolved_at = now() where id = x.id;
    perform maester_letter(x.user_id, '§nw:' || json_build_object('k', 'task', 'kind', x.kind, 'result', res, 'stars', st, 'wood', w, 'grain', g)::text);
  end loop;
end $$;

-- انتهاء الخدمة
create or replace function nw_tick() returns void language plpgsql security definer set search_path = public as $$
declare t nw_terms; n int := 0;
begin
  perform nw_resolve(null);
  for t in select * from nw_terms where status = 'active' and ends_at <= now() order by id for update skip locked loop
    perform nw_resolve(t.user_id);
    update nw_tasks set status = 'done', result = 'cancelled', resolved_at = now() where term_id = t.id and status = 'running';
    update nw_terms set status = 'done', ended_at = t.ends_at, brother = not t.wounded where id = t.id;
    perform maester_letter(t.user_id, '§nw:' || json_build_object('k', 'return', 'early', false, 'brother', not t.wounded, 'days', t.days)::text);
    n := n + 1;
  end loop;
  if n > 0 then begin perform refresh_region_lords(); exception when others then null; end; end if;
end $$;

-- صفحة الجدار
create or replace function nw_state() returns json language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid(); t nw_terms; cur nw_tasks; today nw_tasks;
begin
  if u is null then return null; end if;
  perform nw_resolve(u);
  t := nw_term(u);
  if t.id is null then return json_build_object('active', false); end if;
  select * into cur from nw_tasks where term_id = t.id and status = 'running' order by id desc limit 1;
  select * into today from nw_tasks where term_id = t.id and day = muscat_today() order by id desc limit 1;
  return json_build_object('active', true, 'by', t.by_kind, 'by_name', t.by_name, 'reason', t.reason, 'days', t.days,
    'started_at', t.started_at, 'ends_at', t.ends_at, 'wounded', t.wounded,
    'blocked', coalesce(t.blocked_day = muscat_today(), false),
    'running', case when cur.id is null then null else json_build_object('kind', cur.kind, 'started_at', cur.started_at, 'ends_at', cur.ends_at) end,
    'done_today', today.id is not null and today.status = 'done',
    'today', case when today.id is null then null else json_build_object('kind', today.kind, 'result', today.result, 'stars', today.stars, 'wood', today.wood, 'grain', today.grain) end,
    'hours', json_build_object('guard', gs('nw_guard_hours'), 'short', gs('nw_short_hours'), 'long', gs('nw_long_hours')),
    'log', (select coalesce(json_agg(json_build_object('kind', k.kind, 'result', k.result, 'stars', k.stars, 'wood', k.wood, 'grain', k.grain, 'at', k.resolved_at) order by k.id desc), '[]'::json)
       from nw_tasks k where k.term_id = t.id and k.status = 'done' and k.result <> 'cancelled'));
end $$;

create or replace function nw_start(p_kind text) returns json language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid(); t nw_terms; h numeric; e timestamptz;
begin
  perform assert_open(true);
  if p_kind not in ('guard', 'short', 'long') then raise exception 'اختر مهمتك'; end if;
  perform nw_resolve(u);
  select * into t from nw_terms where user_id = u and status = 'active' and ends_at > now() order by id desc limit 1 for update;
  if not found then raise exception 'لست في الحرس الليلي'; end if;
  if t.blocked_day = muscat_today() then raise exception 'جرحك لم يندمل بعد، فلا مهمة لك اليوم'; end if;
  if exists (select 1 from nw_tasks where term_id = t.id and status = 'running') then raise exception 'مهمتك قائمة الآن'; end if;
  if exists (select 1 from nw_tasks where term_id = t.id and day = muscat_today()) then raise exception 'أديت مهمتك اليوم، فعُد غداً'; end if;
  h := gs('nw_' || p_kind || '_hours');
  e := now() + make_interval(mins => round(h * 60)::int);
  insert into nw_tasks (term_id, user_id, kind, day, ends_at) values (t.id, u, p_kind, muscat_today(), e);
  return json_build_object('ends_at', e);
end $$;

-- للجميع: من في الحرس الآن، ومن نال لقب «أخ الجدار»
create or replace function nw_public() returns json language sql stable security definer set search_path = public as $$
  select json_build_object(
    'active', coalesce((select json_object_agg(user_id, e) from (select user_id, max(ends_at) e from nw_terms where status = 'active' and ends_at > now() group by user_id) z), '{}'::json),
    'brothers', coalesce((select json_object_agg(user_id, true) from (select distinct user_id from nw_terms where brother) z), '{}'::json)) $$;

-- المايستر: الإخوة الآن والسجل
create or replace function admin_nw() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object('max_days', gs('nw_max_days'),
    'active', coalesce((select json_agg(json_build_object('id', t.id, 'user_id', t.user_id, 'name', p.username, 'family', p.family_code, 'by', t.by_kind, 'by_name', t.by_name,
        'reason', t.reason, 'days', t.days, 'started_at', t.started_at, 'ends_at', t.ends_at, 'wounded', t.wounded,
        'task', (select json_build_object('kind', k.kind, 'status', k.status, 'result', k.result, 'ends_at', k.ends_at) from nw_tasks k where k.term_id = t.id order by k.id desc limit 1),
        'tasks', (select count(*) from nw_tasks k where k.term_id = t.id and k.status = 'done' and k.result <> 'cancelled')) order by t.ends_at)
      from nw_terms t join profiles p on p.id = t.user_id where t.status = 'active' and t.ends_at > now()), '[]'::json),
    'hist', coalesce((select json_agg(x order by x.id desc) from (select t.id, t.user_id, p.username name, p.family_code family, t.by_kind by, t.by_name, t.reason, t.days,
        t.started_at, t.ended_at, t.status, t.brother, (select count(*) from nw_tasks k where k.term_id = t.id and k.status = 'done' and k.result <> 'cancelled') tasks
      from nw_terms t join profiles p on p.id = t.user_id where not (t.status = 'active' and t.ends_at > now()) order by t.id desc limit 150) x), '[]'::json),
    'log', coalesce((select json_agg(x order by x.id desc) from (select k.id, k.user_id, p.username name, k.kind, k.result, k.stars, k.wood, k.grain, k.resolved_at
      from nw_tasks k join profiles p on p.id = k.user_id where k.status = 'done' and k.result <> 'cancelled' order by k.id desc limit 100) x), '[]'::json));
end $$;

grant execute on function admin_nw_send(uuid, int, text), king_nw_info(), king_nw_send(uuid, text), admin_nw_release(bigint), nw_state(), nw_start(text), nw_public(), admin_nw() to authenticated;
revoke execute on function nw_send(uuid, int, text, text, uuid), nw_resolve(uuid), nw_tick() from public, anon, authenticated;

-- المنع: لا يهاجم ولا يُهاجَم، ولا يقود حملة ولا ينضم إليها، ولا تُطلق عليه المرتزقة
create or replace function battles_nw() returns trigger language plpgsql security definer set search_path = public as $$
declare nm text;
begin
  if auth.uid() is null or new.attacker_id is distinct from auth.uid() then return new; end if;
  if nw_in(new.attacker_id) then raise exception 'أنت في الحرس الليلي، فلا تهاجم أحداً حتى تنتهي خدمتك'; end if;
  if new.defender_id is not null and nw_in(new.defender_id) then
    select username into nm from profiles where id = new.defender_id;
    raise exception '% في الحرس الليلي على الجدار، فلا يُهاجَم حتى تنتهي خدمته', coalesce(nm, 'هذا اللاعب'); end if;
  return new;
end $$;
drop trigger if exists battles_nw on battles;
create trigger battles_nw before insert on battles for each row execute function battles_nw();

create or replace function campaigns_nw() returns trigger language plpgsql security definer set search_path = public as $$
declare h uuid; nm text;
begin
  if auth.uid() is null or new.leader_id is distinct from auth.uid() then return new; end if;
  if nw_in(new.leader_id) then raise exception 'أنت في الحرس الليلي، فلا تقود حملة حتى تنتهي خدمتك'; end if;
  select holder_id into h from castles where id = new.castle_id;
  if h is not null and nw_in(h) then select username into nm from profiles where id = h;
    raise exception 'حامي هذه القلعة % في الحرس الليلي على الجدار، فلا تُهاجَم حتى تنتهي خدمته', coalesce(nm, ''); end if;
  return new;
end $$;
drop trigger if exists campaigns_nw on campaigns;
create trigger campaigns_nw before insert on campaigns for each row execute function campaigns_nw();

create or replace function campaign_members_nw() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'joined' and new.user_id = auth.uid() and (tg_op = 'INSERT' or old.status is distinct from 'joined') and nw_in(new.user_id) then
    raise exception 'أنت في الحرس الليلي، فلا تنضم إلى حملة حتى تنتهي خدمتك'; end if;
  return new;
end $$;
drop trigger if exists campaign_members_nw on campaign_members;
create trigger campaign_members_nw before insert or update on campaign_members for each row execute function campaign_members_nw();

create or replace function merc_attacks_nw() returns trigger language plpgsql security definer set search_path = public as $$
declare nm text;
begin
  if nw_in(new.target) then select username into nm from profiles where id = new.target;
    raise exception '% في الحرس الليلي على الجدار، فلا تُطلق عليه المرتزقة', coalesce(nm, 'هذا اللاعب'); end if;
  return new;
end $$;
drop trigger if exists merc_attacks_nw on merc_attacks;
create trigger merc_attacks_nw before insert on merc_attacks for each row execute function merc_attacks_nw();

-- مكافأة المقال تنقص وهو في الحرس
create or replace function articles_nw() returns trigger language plpgsql security definer set search_path = public as $$
declare f numeric;
begin
  if not nw_in(new.author_id) then return new; end if;
  f := gs('nw_article_pct') / 100.0;
  new.reward_stars := floor(coalesce(new.reward_stars, 0) * f);
  new.influence_total := floor(coalesce(new.influence_total, 0) * f);
  if new.prop_res is not null then
    new.prop_res := (select coalesce(jsonb_object_agg(key, floor(value::numeric * f)), '{}'::jsonb) from jsonb_each_text(new.prop_res::jsonb) where value ~ '^-?[0-9.]+$');
  end if;
  return new;
end $$;
drop trigger if exists trg_articles_zz_nw on articles;
create trigger trg_articles_zz_nw before insert on articles for each row execute function articles_nw();

-- وما يكسبه من الإعجابات والردود والقراءات
create or replace function profiles_nw_engage() returns trigger language plpgsql security definer set search_path = public as $$
declare f numeric;
begin
  if coalesce(current_setting('app.inf_reason', true), '') not in ('like', 'comment', 'read') or not nw_in(new.id) then return new; end if;
  f := gs('nw_article_pct') / 100.0;
  if new.treasury_stars > old.treasury_stars then new.treasury_stars := old.treasury_stars + floor((new.treasury_stars - old.treasury_stars) * f); end if;
  if new.influence > old.influence then new.influence := old.influence + floor((new.influence - old.influence) * f); end if;
  return new;
end $$;
drop trigger if exists profiles_nw_engage on profiles;
create trigger profiles_nw_engage before update of treasury_stars, influence on profiles for each row execute function profiles_nw_engage();

-- لا يشتري جنوداً من السوق
do $$ declare src text; n text;
begin
  src := pg_get_functiondef('public.buy_units(text,integer)'::regprocedure);
  if position('nw_in' in src) > 0 then return; end if;
  n := regexp_replace(src, E'\\nbegin\\s*\\n', E'\nbegin\n  if nw_in(auth.uid()) then raise exception ''أنت في الحرس الليلي، فلا تشتري جنوداً حتى تنتهي خدمتك''; end if;\n');
  if n = src then raise exception 'لم أجد موضع التعديل في السوق'; end if;
  execute n;
end $$;

-- يخرج من تحالف عائلته ما دام في الحرس (فلا يتبرع في حرب الممالك)
create or replace function in_alliance(p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from alliance_members m join profiles p on p.id = m.user_id and p.family_code = m.family_code
                 join family_alliances a on a.family_code = m.family_code where m.user_id = p_user) and not nw_in(p_user) $$;

-- لا يكون سيد عائلة ولا سيد مملكة ما دام في الحرس
do $$ declare src text; n text;
begin
  src := pg_get_functiondef('public.refresh_region_lords()'::regprocedure);
  if position('nw_in' in src) > 0 then return; end if;
  n := replace(src, 'not p.banned', 'not p.banned and not nw_in(p.id)');
  if n = src then raise exception 'لم أجد موضع التعديل في السيادة'; end if;
  execute n;
end $$;

-- التهديدات لا تصيب قلعته
do $$ declare src text; n text;
begin
  src := pg_get_functiondef('public.resolve_threats()'::regprocedure);
  if position('nw_in' in src) > 0 then return; end if;
  n := replace(src, 'cs.region = t.region and not p.is_admin', 'cs.region = t.region and not p.is_admin and not nw_in(p.id)');
  if n = src then raise exception 'لم أجد موضع التعديل في التهديدات'; end if;
  execute n;
end $$;

-- التحديث الدوري
do $$ declare src text;
begin
  src := pg_get_functiondef('public.system_tick()'::regprocedure);
  if position('nw_tick' in src) = 0 then
    src := regexp_replace(src, 'end\s*\$function\$\s*$', '  begin perform nw_tick(); exception when others then insert into auto_event_errors (step, err) values (''nw_tick'', sqlerrm); end;' || E'\n' || 'end $function$');
    if position('nw_tick' in src) = 0 then raise exception 'لم يُعثر على موضع التحديث التلقائي'; end if;
    execute src;
  end if;
end $$;

select 'تم' as "الحرس الليلي",
  case when position('nw_in' in pg_get_functiondef('public.refresh_region_lords()'::regprocedure)) > 0 then 'تم' else 'لا' end as "السيادة",
  case when position('nw_in' in pg_get_functiondef('public.buy_units(text,integer)'::regprocedure)) > 0 then 'تم' else 'لا' end as "السوق",
  case when position('nw_tick' in pg_get_functiondef('public.system_tick()'::regprocedure)) > 0 then 'تم' else 'لا' end as "التحديث الدوري";
