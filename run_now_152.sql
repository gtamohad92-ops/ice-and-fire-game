-- حرب الممالك: كل جمعة، سيد كل مملكة يجمع مجلسه الحربي ويحشد جيش مملكته ويشن الحرب على مملكة أخرى
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('kw_on', 1, 'حرب الممالك مفعّلة (1 نعم، 0 لا)', 'kwar', 1, 0, 1),
  ('kw_join_hours', 24, 'مدة انضمام سادة الممالك بعد بدء الحرب (ساعات)', 'kwar', 2, 1, 72),
  ('kw_invite_hours', 6, 'مهلة قبول سادة العائلات دعوة المجلس الحربي (ساعات)', 'kwar', 3, 1, 48),
  ('kw_recruit_hours', 24, 'مدة التجنيد (ساعات)', 'kwar', 4, 1, 72),
  ('kw_march_minutes', 60, 'مدة زحف الجيش إلى المملكة المستهدفة (دقائق)', 'kwar', 5, 5, 1440),
  ('kw_season_hours', 60, 'مدة موسم الحرب كاملاً، ثم يعود الجنود إلى أصحابهم (ساعات)', 'kwar', 6, 24, 168),
  ('kw_reward_pct', 15, 'مكافأة متبرعي المملكة المنتصرة: نسبة من قيمة ما تبرعوا به (%)', 'kwar', 7, 0, 100),
  ('kw_lord_inf', 20, 'نفوذ سيد المجلس المنتصر', 'kwar', 8, 0, 1000),
  ('kw_head_inf', 10, 'نفوذ كل سيد عائلة في المجلس المنتصر', 'kwar', 9, 0, 1000),
  ('kw_nomeet_pct', 60, 'زيادة خسائر المملكة التي لم تلاقِ المهاجمين (%)', 'kwar', 10, 0, 300)
on conflict (key) do nothing;

create table if not exists kw_seasons (id bigserial primary key, starts_at timestamptz not null default now(), join_until timestamptz not null, ends_at timestamptz not null,
  status text not null default 'open', closed_at timestamptz);
create table if not exists kw_kingdoms (season_id bigint not null references kw_seasons(id) on delete cascade, region text not null,
  joined_at timestamptz not null default now(), joined_by uuid, council_at timestamptz, recruit_until timestamptz, attacked boolean not null default false,
  primary key (season_id, region));
create table if not exists kw_invites (id bigserial primary key, season_id bigint not null references kw_seasons(id) on delete cascade, region text not null,
  head_id uuid not null references profiles(id) on delete cascade, family_code text not null, invited_by uuid, created_at timestamptz not null default now(),
  expires_at timestamptz not null, status text not null default 'pending', answered_at timestamptz);
create table if not exists kw_donations (id bigserial primary key, season_id bigint not null references kw_seasons(id) on delete cascade, region text not null,
  user_id uuid not null references profiles(id) on delete cascade, family_code text, unit text not null, qty int not null, lost int not null default 0,
  returned boolean not null default false, created_at timestamptz not null default now());
create table if not exists kw_battles (id bigserial primary key, season_id bigint not null references kw_seasons(id) on delete cascade, attacker text not null, defender text not null,
  march_at timestamptz not null default now(), strike_at timestamptz not null, met boolean not null default false, met_at timestamptz, status text not null default 'marching',
  atk_power bigint, def_power bigint, winner text, a_losses jsonb, d_losses jsonb, resolved_at timestamptz);
create table if not exists kw_letters (id bigserial primary key, user_id uuid references profiles(id) on delete cascade, season_id bigint, kind text not null default 'info',
  title text not null, body text not null, data jsonb, created_at timestamptz not null default now(), seen boolean not null default false);
create index if not exists kw_letters_u on kw_letters (user_id, id desc);
create index if not exists kw_don_s on kw_donations (season_id, region);
alter table kw_seasons enable row level security; alter table kw_kingdoms enable row level security; alter table kw_invites enable row level security;
alter table kw_donations enable row level security; alter table kw_battles enable row level security; alter table kw_letters enable row level security;

create or replace function kw_letter(p_to uuid, p_title text, p_body text, p_kind text default 'info', p_data jsonb default null) returns void
language sql security definer set search_path = public as $$
  insert into kw_letters (user_id, season_id, kind, title, body, data) values (p_to, (select max(id) from kw_seasons), p_kind, p_title, p_body, p_data) $$;
create or replace function kw_season() returns kw_seasons language sql stable security definer set search_path = public as $$
  select * from kw_seasons where status = 'open' order by id desc limit 1 $$;
create or replace function kw_lord(p_region text) returns uuid language sql stable security definer set search_path = public as $$
  select id from region_lords where region = p_region $$;
create or replace function kw_region_of(p_user uuid) returns text language sql stable security definer set search_path = public as $$
  select f.region from profiles p join families f on f.code = p.family_code where p.id = p_user $$;
create or replace function kw_unit_ok(p_unit text) returns boolean language sql immutable as $$ select p_unit not in ('spies', 'watchmen', 'dragon') $$;
create or replace function kw_pool(p_season bigint, p_region text) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(unit, n), '{}'::jsonb) from (select unit, sum(qty - lost) n from kw_donations where season_id = p_season and region = p_region group by unit having sum(qty - lost) > 0) z $$;
create or replace function kw_power(p_pool jsonb, p_kind text) returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(sum((p_pool ->> u.code)::bigint * case when p_kind = 'atk' then u.attack else u.defense end), 0)::bigint from units u where p_pool ? u.code $$;
create or replace function kw_heads(p_season bigint, p_region text) returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(head_id), '{}') from kw_invites where season_id = p_season and region = p_region and status = 'accepted' $$;
create or replace function kw_people(p_season bigint, p_region text) returns setof uuid language sql stable security definer set search_path = public as $$
  select kw_lord(p_region) where kw_lord(p_region) is not null
  union select unnest(kw_heads(p_season, p_region))
  union select distinct user_id from kw_donations where season_id = p_season and region = p_region $$;

-- بدء موسم الحرب كل جمعة، ومتابعة مراحله
create or replace function kw_start(p_force boolean default false) returns bigint language plpgsql security definer set search_path = public as $$
declare s kw_seasons; r record; b text;
begin
  if not p_force and (gs('kw_on') <> 1 or extract(dow from now() at time zone 'Asia/Muscat') <> 5) then return null; end if;
  if exists (select 1 from kw_seasons where status = 'open') then return null; end if;
  if not p_force and exists (select 1 from kw_seasons where (starts_at at time zone 'Asia/Muscat')::date = muscat_today()) then return null; end if;
  insert into kw_seasons (join_until, ends_at) values (now() + make_interval(hours => gs('kw_join_hours')::int), now() + make_interval(hours => gs('kw_season_hours')::int)) returning * into s;
  b := 'السيدات والسادة في ممالك وستروس السبع،' || E'\n\n' || 'دقّت طبول الحرب في الممالك. لسادة الممالك ' || gs('kw_join_hours')::int || ' ساعة ليعلنوا انضمام ممالكهم إلى الحرب، ويجمعوا مجالسهم الحربية، ويحشدوا جيوشهم.'
    || E'\n\n' || 'ومن انضمت مملكته فلأبنائها أن يتبرعوا بجنودهم لجيشها من نافذة تحالف عائلتهم، متى دعاهم سيد عائلتهم. ولمتبرعي المملكة المنتصرة مكافأة من خزينة التاج.';
  insert into messages (title, body, sender) values ('بدأت حرب الممالك', b, 'war');
  insert into news (body, kind) values ('دقّت طبول حرب الممالك، وعلى سادة الممالك أن يعلنوا انضمامهم', 'maester');
  for r in select region, id from region_lords where id is not null loop
    perform kw_letter(r.id, 'المجلس الحربي ينتظرك', 'بدأت حرب الممالك، وأنت سيد ' || r.region || '. أعلن انضمام مملكتك إلى الحرب من صفحة «حرب الممالك» قبل أن تنقضي مهلة الانضمام، ثم اختر ثلاثة من سادة عائلات مملكتك ليكونوا مجلسك الحربي.', 'join');
  end loop;
  insert into kw_letters (user_id, season_id, kind, title, body) values (null, s.id, 'admin', 'بدأ موسم حرب الممالك', 'بدأ الموسم، والانضمام مفتوح حتى ' || ar_when(s.join_until) || '، ويُختم الموسم ويعود الجنود ' || ar_when(s.ends_at) || '.');
  return s.id;
end $$;

create or replace function kw_tick() returns void language plpgsql security definer set search_path = public as $$
declare s kw_seasons; k record; i record; bt record;
begin
  perform kw_start(false);
  s := kw_season();
  if s.id is null then return; end if;
  -- انتهاء مهلة الدعوات
  for i in select * from kw_invites where season_id = s.id and status = 'pending' and expires_at <= now() loop
    update kw_invites set status = 'expired', answered_at = now() where id = i.id;
    perform kw_letter(kw_lord(i.region), 'انقضت مهلة دعوة', 'انقضت مهلة الست ساعات ولم يرد ' || (select username from profiles where id = i.head_id) || ' على دعوتك إلى المجلس الحربي. اختر سيد عائلة آخر.', 'invite');
  end loop;
  -- انتهاء التجنيد
  for k in select * from kw_kingdoms where season_id = s.id and recruit_until is not null and recruit_until <= now() and council_at is not null and not exists (select 1 from kw_letters l where l.kind = 'ready' and l.season_id = s.id and l.data ->> 'region' = kw_kingdoms.region) loop
    perform kw_letter(kw_lord(k.region), 'انتهى التجنيد', 'انتهى التجنيد في ' || k.region || '، وجيش المملكة جاهز. اختر المملكة التي تشن عليها الحرب من صفحة «حرب الممالك».', 'ready', jsonb_build_object('region', k.region));
  end loop;
  -- وقوع المعارك
  for bt in select * from kw_battles where season_id = s.id and status = 'marching' and strike_at <= now() order by strike_at loop
    perform kw_resolve(bt.id);
  end loop;
  -- ختم الموسم
  if s.ends_at <= now() then perform kw_close(s.id, false); end if;
end $$;

create or replace function kw_return(p_season bigint) returns void language plpgsql security definer set search_path = public as $$
declare d record;
begin
  for d in select user_id, unit, sum(qty - lost) n from kw_donations where season_id = p_season and not returned group by user_id, unit loop
    if d.n > 0 then
      insert into armies (user_id, unit, quantity) values (d.user_id, d.unit, d.n) on conflict (user_id, unit) do update set quantity = armies.quantity + excluded.quantity;
    end if;
  end loop;
  update kw_donations set returned = true where season_id = p_season;
end $$;

create or replace function kw_close(p_season bigint, p_cancel boolean) returns void language plpgsql security definer set search_path = public as $$
declare u uuid;
begin
  update kw_battles set status = 'cancelled' where season_id = p_season and status = 'marching';
  update kw_invites set status = 'expired', answered_at = now() where season_id = p_season and status = 'pending';
  for u in select distinct user_id from kw_donations where season_id = p_season and not returned and qty > lost loop
    perform kw_letter(u, case when p_cancel then 'أُلغيت الحرب وعاد جنودك' else 'انتهت الحرب وعاد جنودك' end,
      case when p_cancel then 'ألغى المايستر الأكبر حرب الممالك لهذا الأسبوع، فعاد إليك كل من تبرعت به من جنودك.' else 'خُتم موسم حرب الممالك، فعاد إليك من نجا من الجنود الذين تبرعت بهم.' end, 'back');
  end loop;
  perform kw_return(p_season);
  update kw_seasons set status = 'closed', closed_at = now() where id = p_season;
  insert into kw_letters (user_id, season_id, kind, title, body) values (null, p_season, 'admin', case when p_cancel then 'أُلغي موسم الحرب' else 'خُتم موسم الحرب' end, 'عاد الجنود الناجون إلى أصحابهم.');
end $$;

-- إعلان الانضمام
create or replace function kw_join() returns void language plpgsql security definer set search_path = public as $$
declare s kw_seasons := kw_season(); rg text := kw_region_of(auth.uid());
begin
  perform assert_open();
  if s.id is null then raise exception 'لا حرب قائمة الآن'; end if;
  if kw_lord(rg) is distinct from auth.uid() then raise exception 'الانضمام لسيد المملكة وحده'; end if;
  if now() > s.join_until then raise exception 'انقضت مهلة الانضمام'; end if;
  if exists (select 1 from kw_kingdoms where season_id = s.id and region = rg) then raise exception 'انضمت مملكتك بالفعل'; end if;
  insert into kw_kingdoms (season_id, region, joined_by) values (s.id, rg, auth.uid());
  insert into news (body, kind) values (rg || ' تنضم إلى حرب الممالك', 'maester');
  insert into kw_letters (user_id, season_id, kind, title, body) values (null, s.id, 'admin', rg || ' انضمت إلى الحرب', (select username from profiles where id = auth.uid()) || ' أعلن انضمام ' || rg || ' إلى الحرب.');
end $$;

-- دعوة سادة العائلات إلى المجلس الحربي
create or replace function kw_candidates() returns json language plpgsql stable security definer set search_path = public as $$
declare s kw_seasons := kw_season(); rg text := kw_region_of(auth.uid());
begin
  if s.id is null or kw_lord(rg) is distinct from auth.uid() then return '[]'::json; end if;
  return (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'family_code', f.code, 'family', f.name_ar, 'power', (army_power(p.id)).def + (army_power(p.id)).atk,
      'alliance', exists (select 1 from family_alliances fa where fa.family_code = f.code),
      'invite', (select status from kw_invites i where i.season_id = s.id and i.head_id = p.id order by id desc limit 1)) order by (army_power(p.id)).def + (army_power(p.id)).atk desc), '[]'::json)
    from family_heads h join families f on f.code = h.family_code join profiles p on p.id = h.id where f.region = rg and p.id <> auth.uid());
end $$;

create or replace function kw_invite(p_head uuid) returns void language plpgsql security definer set search_path = public as $$
declare s kw_seasons := kw_season(); rg text := kw_region_of(auth.uid()); fc text; k kw_kingdoms;
begin
  perform assert_open();
  if s.id is null then raise exception 'لا حرب قائمة الآن'; end if;
  if kw_lord(rg) is distinct from auth.uid() then raise exception 'المجلس الحربي لسيد المملكة وحده'; end if;
  select * into k from kw_kingdoms where season_id = s.id and region = rg;
  if k.region is null then raise exception 'أعلن انضمام مملكتك أولاً'; end if;
  if k.council_at is not null then raise exception 'اكتمل مجلسك الحربي'; end if;
  select h.family_code into fc from family_heads h join families f on f.code = h.family_code where h.id = p_head and f.region = rg;
  if fc is null then raise exception 'ليس سيد عائلة في مملكتك'; end if;
  if not exists (select 1 from family_alliances where family_code = fc) then raise exception 'عائلته لم تفتتح تحالفها، ولا يُجنَّد إلا من التحالف'; end if;
  if exists (select 1 from kw_invites where season_id = s.id and head_id = p_head and status in ('pending', 'accepted')) then raise exception 'دعوته قائمة بالفعل'; end if;
  if (select count(*) from kw_invites where season_id = s.id and region = rg and status in ('pending', 'accepted')) >= 3 then raise exception 'المجلس ثلاثة سادة فقط'; end if;
  insert into kw_invites (season_id, region, head_id, family_code, invited_by, expires_at) values (s.id, rg, p_head, fc, auth.uid(), now() + make_interval(hours => gs('kw_invite_hours')::int));
  perform kw_letter(p_head, 'دعوة إلى المجلس الحربي', (select username from profiles where id = auth.uid()) || '، سيد ' || rg || '، يدعوك إلى مجلسه الحربي في حرب الممالك. اقبل الدعوة من صفحة «حرب الممالك» خلال ' || gs('kw_invite_hours')::int || ' ساعات، فإذا اكتمل المجلس فُتح التجنيد في تحالف عائلتك.', 'invite');
end $$;

create or replace function kw_respond(p_invite bigint, p_accept boolean) returns void language plpgsql security definer set search_path = public as $$
declare i kw_invites; s kw_seasons := kw_season(); n int; hn text;
begin
  perform assert_open();
  select * into i from kw_invites where id = p_invite and head_id = auth.uid() for update;
  if not found or i.status <> 'pending' then raise exception 'لا دعوة قائمة'; end if;
  if i.expires_at <= now() then raise exception 'انقضت مهلة الدعوة'; end if;
  select username into hn from profiles where id = auth.uid();
  update kw_invites set status = case when p_accept then 'accepted' else 'declined' end, answered_at = now() where id = i.id;
  perform kw_letter(kw_lord(i.region), case when p_accept then hn || ' قبل دعوتك' else hn || ' اعتذر عن دعوتك' end,
    case when p_accept then hn || ' انضم إلى مجلسك الحربي.' else hn || ' اعتذر عن مجلسك الحربي، فاختر سيد عائلة آخر.' end, 'invite');
  if p_accept then
    select count(*) into n from kw_invites where season_id = i.season_id and region = i.region and status = 'accepted';
    if n >= 3 then
      update kw_kingdoms set council_at = now(), recruit_until = now() + make_interval(hours => gs('kw_recruit_hours')::int) where season_id = i.season_id and region = i.region;
      perform kw_letter(u, 'اكتمل المجلس الحربي وفُتح التجنيد', 'اكتمل المجلس الحربي في ' || i.region || '، وفُتح التجنيد في تحالفات عائلات المجلس مدة ' || gs('kw_recruit_hours')::int || ' ساعة. ادعُ أبناء عائلتك إلى التبرع بجنودهم.', 'council')
        from unnest(array[kw_lord(i.region)] || kw_heads(i.season_id, i.region)) u;
      insert into alliance_messages (family_code, user_id, body)
        select v.family_code, v.head_id, 'اكتمل المجلس الحربي في ' || i.region || ' وفُتح التجنيد لحرب الممالك. من استطاع منكم أن يتبرع بجنوده لجيش المملكة فليفعل من نافذة التحالف أو من صفحة «حرب الممالك».'
        from kw_invites v where v.season_id = i.season_id and v.region = i.region and v.status = 'accepted';
      insert into news (body, kind) values ('اكتمل المجلس الحربي في ' || i.region || ' وبدأ التجنيد', 'maester');
      insert into kw_letters (user_id, season_id, kind, title, body) values (null, i.season_id, 'admin', 'اكتمل المجلس الحربي في ' || i.region, 'بدأ التجنيد في ' || i.region || ' ويستمر حتى ' || ar_when(now() + make_interval(hours => gs('kw_recruit_hours')::int)) || '.');
    end if;
  end if;
end $$;

-- التبرع بالجنود
create or replace function kw_my_recruit() returns json language plpgsql stable security definer set search_path = public as $$
declare s kw_seasons := kw_season(); me profiles; rg text; k kw_kingdoms;
begin
  select * into me from profiles where id = auth.uid();
  if s.id is null or me.id is null then return null; end if;
  rg := kw_region_of(me.id);
  select * into k from kw_kingdoms where season_id = s.id and region = rg;
  if k.council_at is null or k.recruit_until <= now() then return null; end if;
  if not exists (select 1 from kw_invites where season_id = s.id and region = rg and status = 'accepted' and family_code = me.family_code) then return null; end if;
  if not in_alliance(me.id) then return null; end if;
  return json_build_object('region', rg, 'until', k.recruit_until,
    'army', (select coalesce(json_agg(json_build_object('unit', a.unit, 'name', u.name_ar, 'qty', a.quantity) order by u.sort), '[]'::json) from armies a join units u on u.code = a.unit where a.user_id = me.id and a.quantity > 0 and kw_unit_ok(a.unit)),
    'mine', (select coalesce(json_object_agg(unit, n), '{}'::json) from (select unit, sum(qty) n from kw_donations where season_id = s.id and user_id = me.id group by unit) z),
    'total', (select coalesce(sum(qty), 0) from kw_donations where season_id = s.id and region = rg));
end $$;

create or replace function kw_donate(p_unit text, p_qty int) returns void language plpgsql security definer set search_path = public as $$
declare s kw_seasons := kw_season(); me profiles; r json; have int;
begin
  perform assert_open();
  r := kw_my_recruit();
  if r is null then raise exception 'التجنيد غير مفتوح لك الآن'; end if;
  if not kw_unit_ok(p_unit) or coalesce(p_qty, 0) < 1 then raise exception 'اختر وحدة وعدداً صحيحاً'; end if;
  select * into me from profiles where id = auth.uid();
  select quantity into have from armies where user_id = me.id and unit = p_unit for update;
  if coalesce(have, 0) < p_qty then raise exception 'لا تملك هذا العدد'; end if;
  update armies set quantity = quantity - p_qty where user_id = me.id and unit = p_unit;
  insert into kw_donations (season_id, region, user_id, family_code, unit, qty) values (s.id, r ->> 'region', me.id, me.family_code, p_unit, p_qty);
end $$;

-- اختيار المملكة المستهدفة
create or replace function kw_target(p_region text) returns void language plpgsql security definer set search_path = public as $$
declare s kw_seasons := kw_season(); rg text := kw_region_of(auth.uid()); k kw_kingdoms; t kw_kingdoms; st timestamptz; u uuid;
begin
  perform assert_open();
  if s.id is null then raise exception 'لا حرب قائمة الآن'; end if;
  if kw_lord(rg) is distinct from auth.uid() then raise exception 'الحرب يشنها سيد المملكة وحده'; end if;
  select * into k from kw_kingdoms where season_id = s.id and region = rg;
  if k.council_at is null then raise exception 'لم يكتمل مجلسك الحربي'; end if;
  if k.recruit_until > now() then raise exception 'لم ينتهِ التجنيد بعد'; end if;
  if exists (select 1 from kw_battles where season_id = s.id and attacker = rg and status <> 'cancelled') then raise exception 'شننت حربك لهذا الأسبوع'; end if;
  if kw_power(kw_pool(s.id, rg), 'atk') <= 0 then raise exception 'لا جنود في جيش مملكتك'; end if;
  if p_region = rg then raise exception 'اختر مملكة أخرى'; end if;
  select * into t from kw_kingdoms where season_id = s.id and region = p_region;
  if t.region is null then raise exception 'هذه المملكة لم تنضم إلى الحرب'; end if;
  if exists (select 1 from kw_battles where season_id = s.id and (defender = p_region or (attacker = p_region and defender = rg)) and status <> 'cancelled') then raise exception 'هذه المملكة تواجه حرباً أخرى هذا الأسبوع'; end if;
  st := now() + make_interval(mins => gs('kw_march_minutes')::int);
  insert into kw_battles (season_id, attacker, defender, strike_at) values (s.id, rg, p_region, st);
  for u in select * from kw_people(s.id, p_region) loop
    perform kw_letter(u, rg || ' تزحف عليكم', 'جيوش ' || rg || ' تزحف نحو ' || p_region || '، وتبلغها خلال ' || gs('kw_march_minutes')::int || ' دقيقة. على سيد المملكة أن يخرج للقائها من صفحة «حرب الممالك»، وإلا دافعت المملكة من وراء أسوارها وكانت خسائرها أكبر بكثير.', 'attack', jsonb_build_object('attacker', rg));
  end loop;
  for u in select * from kw_people(s.id, rg) loop
    perform kw_letter(u, 'الزحف على ' || p_region, 'أمر سيد ' || rg || ' جيش المملكة بالزحف على ' || p_region || '، ويبلغها خلال ' || gs('kw_march_minutes')::int || ' دقيقة.', 'march');
  end loop;
  insert into messages (title, body, sender) values (rg || ' تزحف على ' || p_region, 'السيدات والسادة في ممالك وستروس السبع،' || E'\n\n' || 'خرجت جيوش ' || rg || ' زاحفة نحو ' || p_region || '، والمعركة بعد ' || gs('kw_march_minutes')::int || ' دقيقة.', 'war');
  insert into news (body, kind) values ('جيوش ' || rg || ' تزحف على ' || p_region, 'maester');
  insert into kw_letters (user_id, season_id, kind, title, body) values (null, s.id, 'admin', rg || ' تزحف على ' || p_region, 'تقع المعركة ' || ar_when(st) || '.');
end $$;

create or replace function kw_meet(p_battle bigint) returns void language plpgsql security definer set search_path = public as $$
declare b kw_battles; rg text := kw_region_of(auth.uid());
begin
  perform assert_open();
  select * into b from kw_battles where id = p_battle for update;
  if not found or b.status <> 'marching' then raise exception 'لا معركة قائمة'; end if;
  if b.defender <> rg or kw_lord(rg) is distinct from auth.uid() then raise exception 'الخروج للقاء لسيد المملكة المهاجَمة وحده'; end if;
  if b.met then raise exception 'خرجت للقائهم بالفعل'; end if;
  update kw_battles set met = true, met_at = now() where id = b.id;
  insert into news (body, kind) values ('جيوش ' || b.defender || ' تخرج للقاء ' || b.attacker, 'maester');
end $$;

-- حسم المعركة
create or replace function kw_apply_losses(p_season bigint, p_region text, p_rate numeric) returns jsonb language plpgsql security definer set search_path = public as $$
declare d record; l int; tot jsonb := '{}'::jsonb;
begin
  for d in select * from kw_donations where season_id = p_season and region = p_region and qty > lost for update loop
    l := floor((d.qty - d.lost) * p_rate + random())::int;
    l := least(l, d.qty - d.lost);
    if l > 0 then
      update kw_donations set lost = lost + l where id = d.id;
      tot := jsonb_set(tot, array[d.unit], to_jsonb(coalesce((tot ->> d.unit)::int, 0) + l));
    end if;
  end loop;
  return tot;
end $$;

create or replace function kw_resolve(p_battle bigint) returns void language plpgsql security definer set search_path = public as $$
declare b kw_battles; pa jsonb; pd jsonb; a bigint; d bigint; ra numeric; rd numeric; aw boolean; wr text; lr text; la jsonb; ld jsonb;
  wrate numeric; lrate numeric; u uuid; pay bigint; dn record; heads uuid[]; nomeet numeric := 1 + gs('kw_nomeet_pct') / 100.0;
begin
  select * into b from kw_battles where id = p_battle for update;
  if not found or b.status <> 'marching' then return; end if;
  pa := kw_pool(b.season_id, b.attacker); pd := kw_pool(b.season_id, b.defender);
  a := kw_power(pa, 'atk'); d := kw_power(pd, 'def');
  if not b.met then d := (d * 0.8)::bigint; end if;
  ra := a * (0.85 + random() * 0.3); rd := d * (0.85 + random() * 0.3);
  aw := ra > rd;
  wr := case when aw then b.attacker else b.defender end; lr := case when aw then b.defender else b.attacker end;
  wrate := 0.08 + random() * 0.12; lrate := 0.3 + random() * 0.2;
  la := kw_apply_losses(b.season_id, b.attacker, case when aw then wrate else lrate end);
  ld := kw_apply_losses(b.season_id, b.defender, least(0.9, (case when aw then lrate else wrate end) * case when b.met then 1 else nomeet end));
  update kw_battles set status = 'done', atk_power = a, def_power = d, winner = wr, a_losses = la, d_losses = ld, resolved_at = now() where id = b.id;
  -- مكافأة متبرعي المنتصر ونفوذ مجلسه
  for dn in select user_id, sum((qty) * un.price_stars) v from kw_donations x join units un on un.code = x.unit where x.season_id = b.season_id and x.region = wr group by user_id loop
    pay := (dn.v * gs('kw_reward_pct') / 100)::bigint;
    if pay > 0 then update profiles set treasury_stars = treasury_stars + pay where id = dn.user_id; end if;
    perform kw_letter(dn.user_id, 'انتصرت ' || wr, 'انتصر جيش ' || wr || ' على ' || lr || '. ولك من خزينة التاج مكافأة على ما تبرعت به من جنود: ' || coalesce(tn_coins(pay), 'لا شيء') || '. ويعود إليك من نجا من جنودك عند ختم موسم الحرب.', 'win', jsonb_build_object('battle', b.id, 'pay', pay));
  end loop;
  if kw_lord(wr) is not null then perform add_influence(kw_lord(wr), gs('kw_lord_inf')::bigint); end if;
  heads := kw_heads(b.season_id, wr);
  if heads is not null then perform add_influence(h, gs('kw_head_inf')::bigint) from unnest(heads) h; end if;
  for u in select distinct user_id from kw_donations where season_id = b.season_id and region = lr loop
    perform kw_letter(u, 'هُزمت ' || lr, 'هُزم جيش ' || lr || ' أمام ' || wr || '. ويعود إليك من نجا من جنودك عند ختم موسم الحرب.', 'lose', jsonb_build_object('battle', b.id));
  end loop;
  for u in select * from kw_people(b.season_id, wr) where not exists (select 1 from kw_donations where season_id = b.season_id and region = wr and user_id = kw_people) loop
    perform kw_letter(u, 'انتصرت ' || wr, 'انتصر جيش ' || wr || ' على ' || lr || '.', 'win', jsonb_build_object('battle', b.id));
  end loop;
  for u in select * from kw_people(b.season_id, lr) where not exists (select 1 from kw_donations where season_id = b.season_id and region = lr and user_id = kw_people) loop
    perform kw_letter(u, 'هُزمت ' || lr, 'هُزم جيش ' || lr || ' أمام ' || wr || '.', 'lose', jsonb_build_object('battle', b.id));
  end loop;
  insert into messages (title, body, sender) values ('انتصرت ' || wr || ' على ' || lr, 'السيدات والسادة في ممالك وستروس السبع،' || E'\n\n' || 'التقى جيش ' || b.attacker || ' وجيش ' || b.defender
    || case when b.met then ' في الميدان' else ' عند أسوار ' || b.defender || '، إذ لم تخرج للقاء المهاجمين' end || '، فكان النصر لـ' || wr || '.', 'war');
  insert into news (body, kind) values ('انتصرت ' || wr || ' على ' || lr || ' في حرب الممالك', 'maester');
  insert into kw_letters (user_id, season_id, kind, title, body, data) values (null, b.season_id, 'admin', 'معركة ' || b.attacker || ' و' || b.defender, 'انتصرت ' || wr || '.', jsonb_build_object('battle', b.id));
end $$;

-- ما يراه اللاعب
create or replace function kw_info() returns json language plpgsql stable security definer set search_path = public as $$
declare s kw_seasons := kw_season(); me profiles; rg text; last kw_seasons;
begin
  select * into me from profiles where id = auth.uid();
  rg := kw_region_of(me.id);
  if s.id is null then select * into last from kw_seasons where status = 'closed' order by id desc limit 1; end if;
  return json_build_object('on', gs('kw_on') = 1, 'region', rg, 'lord', kw_lord(rg) = me.id,
    'season', case when s.id is null then null else json_build_object('id', s.id, 'starts_at', s.starts_at, 'join_until', s.join_until, 'ends_at', s.ends_at) end,
    'kingdoms', (select json_agg(json_build_object('region', r.region, 'lord', (select username from profiles where id = r.id), 'lord_id', r.id,
        'lord_family', (select family_code from profiles where id = r.id),
        'joined', k.region is not null, 'council_at', k.council_at, 'recruit_until', k.recruit_until,
        'heads', (select coalesce(json_agg(json_build_object('id', i.head_id, 'name', p.username, 'family_code', i.family_code, 'status', i.status, 'expires_at', i.expires_at) order by i.id), '[]'::json)
           from kw_invites i join profiles p on p.id = i.head_id where i.season_id = s.id and i.region = r.region and i.status in ('pending', 'accepted')),
        'soldiers', (select coalesce(sum(qty - lost), 0) from kw_donations where season_id = s.id and region = r.region),
        'donors', (select count(distinct user_id) from kw_donations where season_id = s.id and region = r.region)) order by r.region)
      from (select f.region, rl.id from (select distinct region from families) f left join region_lords rl on rl.region = f.region) r
      left join kw_kingdoms k on k.season_id = s.id and k.region = r.region),
    'battles', (select coalesce(json_agg(json_build_object('id', b.id, 'attacker', b.attacker, 'defender', b.defender, 'strike_at', b.strike_at, 'met', b.met, 'status', b.status,
        'winner', b.winner, 'a_losses', b.a_losses, 'd_losses', b.d_losses) order by b.id), '[]'::json) from kw_battles b where b.season_id = coalesce(s.id, last.id) and b.status <> 'cancelled'),
    'invite', (select json_build_object('id', i.id, 'region', i.region, 'lord', (select username from profiles where id = i.invited_by), 'expires_at', i.expires_at)
       from kw_invites i where i.season_id = s.id and i.head_id = me.id and i.status = 'pending' and i.expires_at > now() order by i.id desc limit 1),
    'recruit', kw_my_recruit(),
    'my_donations', (select coalesce(json_agg(json_build_object('unit', unit, 'qty', qty, 'lost', lost)), '[]'::json) from kw_donations where season_id = coalesce(s.id, last.id) and user_id = me.id),
    'last', case when last.id is null then null else json_build_object('id', last.id, 'closed_at', last.closed_at) end);
end $$;

create or replace function my_kw_letters() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', l.id, 'title', l.title, 'body', l.body, 'kind', l.kind, 'data', l.data, 'created_at', l.created_at, 'seen', l.seen) order by l.id desc), '[]'::json)
  from (select * from kw_letters where user_id = auth.uid() order by id desc limit 60) l $$;
create or replace function mark_kw_letters_read() returns void language sql security definer set search_path = public as $$
  update kw_letters set seen = true where user_id = auth.uid() and not seen $$;

-- لوحة المايستر
create or replace function admin_kwar() returns json language plpgsql stable security definer set search_path = public as $$
declare s kw_seasons := kw_season(); sid bigint;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  sid := coalesce(s.id, (select max(id) from kw_seasons));
  return json_build_object('on', gs('kw_on') = 1, 'open', s.id is not null,
    'season', (select row_to_json(x) from kw_seasons x where x.id = sid),
    'kingdoms', (select coalesce(json_agg(json_build_object('region', k.region, 'lord', (select username from profiles where id = kw_lord(k.region)), 'council_at', k.council_at, 'recruit_until', k.recruit_until,
        'heads', (select coalesce(json_agg(json_build_object('name', p.username, 'status', i.status, 'family_code', i.family_code)), '[]'::json) from kw_invites i join profiles p on p.id = i.head_id where i.season_id = sid and i.region = k.region and i.status in ('pending','accepted')),
        'pool', kw_pool(sid, k.region), 'atk', kw_power(kw_pool(sid, k.region), 'atk'), 'def', kw_power(kw_pool(sid, k.region), 'def'),
        'donors', (select coalesce(json_agg(json_build_object('name', p.username, 'family_code', z.family_code, 'n', z.n, 'lost', z.lost) order by z.n desc), '[]'::json)
           from (select user_id, family_code, sum(qty) n, sum(lost) lost from kw_donations where season_id = sid and region = k.region group by user_id, family_code) z join profiles p on p.id = z.user_id)) order by k.joined_at), '[]'::json)
      from kw_kingdoms k where k.season_id = sid),
    'battles', (select coalesce(json_agg(row_to_json(b) order by b.id), '[]'::json) from kw_battles b where b.season_id = sid),
    'log', (select coalesce(json_agg(json_build_object('at', l.created_at, 'title', l.title, 'body', l.body) order by l.id desc), '[]'::json) from (select * from kw_letters where user_id is null order by id desc limit 100) l),
    'history', (select coalesce(json_agg(json_build_object('id', x.id, 'starts_at', x.starts_at, 'status', x.status,
        'battles', (select coalesce(json_agg(json_build_object('a', b.attacker, 'd', b.defender, 'w', b.winner)), '[]'::json) from kw_battles b where b.season_id = x.id and b.status = 'done')) order by x.id desc), '[]'::json)
      from (select * from kw_seasons order by id desc limit 12) x));
end $$;

create or replace function admin_kwar_action(p_action text) returns void language plpgsql security definer set search_path = public as $$
declare s kw_seasons := kw_season();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_action = 'on' then update game_settings set value = 1 where key = 'kw_on';
  elsif p_action = 'off' then update game_settings set value = 0 where key = 'kw_on';
  elsif p_action = 'start' then
    if s.id is not null then raise exception 'موسم الحرب قائم بالفعل'; end if;
    perform kw_start(true);
  elsif p_action = 'cancel' then
    if s.id is null then raise exception 'لا موسم قائم'; end if;
    perform kw_close(s.id, true);
    insert into messages (title, body, sender) values ('أُلغيت حرب الممالك', 'السيدات والسادة في ممالك وستروس السبع،' || E'\n\n' || 'أمر المايستر الأكبر بإيقاف حرب الممالك لهذا الأسبوع، وعاد إلى كل متبرع ما تبرع به من جنود.', 'war');
  else raise exception 'أمر غير معروف'; end if;
end $$;
grant execute on function kw_join(), kw_candidates(), kw_invite(uuid), kw_respond(bigint, boolean), kw_my_recruit(), kw_donate(text, int), kw_target(text), kw_meet(bigint),
  kw_info(), my_kw_letters(), mark_kw_letters_read(), admin_kwar(), admin_kwar_action(text) to authenticated;
revoke execute on function kw_start(boolean), kw_tick(), kw_close(bigint, boolean), kw_resolve(bigint), kw_return(bigint), kw_apply_losses(bigint, text, numeric) from public, anon, authenticated;

-- التنبيهات والتشغيل الذاتي
do $$ declare src text;
begin
  src := pg_get_functiondef('admin_chat_new'::regproc);
  if position('''kwar''' in src) = 0 then
    src := replace(src, '''tknight'', (select count(*)', '''kwar'', (select count(*) from kw_letters where user_id is null and not seen),' || E'\n    ' || '''tknight'', (select count(*)');
    execute src;
  end if;
  src := pg_get_functiondef('admin_chat_seen'::regproc);
  if position('''kwar''' in src) = 0 then
    src := replace(src, 'elsif p_kind = ''all'' then', 'elsif p_kind = ''kwar'' then update kw_letters set seen = true where user_id is null and not seen; return;' || E'\n  ' || 'elsif p_kind = ''all'' then');
    execute src;
  end if;
  src := pg_get_functiondef('system_tick()'::regprocedure);
  if position('kw_tick' in src) = 0 then
    src := replace(src, '  begin perform resolve_tourney();', '  begin perform kw_tick(); exception when others then insert into auto_event_errors (step, err) values (''kw_tick'', sqlerrm); end;' || E'\n' || '  begin perform resolve_tourney();');
    execute src;
  end if;
end $$;
do $$ declare src text;
begin
  src := pg_get_functiondef('admin_send_as'::regproc);
  src := replace(src, 'p_sender not in (''gold'', ''bank'', ''tourney'')', 'p_sender not in (''gold'', ''bank'', ''tourney'', ''war'')');
  execute src;
end $$;
select 'تم' as "حرب الممالك";
