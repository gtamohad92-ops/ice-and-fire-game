-- سيد العائلة (أعلى نفوذ فيها) يحمل لقب مقرّها، ومن يحمي القلعة بجيشه صار «حاميها»، وتحالف العائلة
create table if not exists family_heads (family_code text primary key, id uuid references profiles(id) on delete cascade);
alter table family_heads enable row level security;

create or replace function family_head_id(p_family text) returns uuid
language sql stable security definer set search_path = public as $$
  select coalesce((select h.id from family_heads h join profiles p on p.id = h.id where h.family_code = p_family and p.family_code = p_family and not p.banned),
    (select p.id from profiles p where p.family_code = p_family and not p.is_admin and not p.banned order by p.influence desc, p.created_at limit 1)) $$;

create or replace function refresh_region_lords() returns void
language plpgsql security definer set search_path = public as $$
declare k uuid;
begin
  select id into k from court_snapshot where rk = 1;
  delete from region_lords;
  insert into region_lords (region, id, influence)
    select distinct on (f.region) f.region, p.id, p.influence
    from profiles p join families f on f.code = p.family_code
    where not p.is_admin and not p.banned and p.influence > 0 and f.region <> 'أراضي التاج' and p.id is distinct from k
    order by f.region, p.influence desc, p.created_at;
  delete from family_heads;
  insert into family_heads (family_code, id)
    select distinct on (p.family_code) p.family_code, p.id from profiles p
    where not p.is_admin and not p.banned and p.family_code is not null
    order by p.family_code, p.influence desc, p.created_at;
end $$;
revoke execute on function refresh_region_lords() from public, anon, authenticated;

drop function if exists player_honors();
create or replace function player_honors()
returns table(id uuid, court text, lord text, lord_region text, protector boolean, castle_title text, head_title text)
language sql stable security definer set search_path = public as $$
  with players as (
    select p.id, p.gender, p.family_code from profiles p where not p.is_admin
  ), top_family as (select code from family_ranking() where rank = 1 and castles > 0)
  select p.id,
    (select case when p.gender = 'f' then t.title_f else t.title_m end from court_snapshot c join titles t on t.rank = c.rk where c.id = p.id),
    (select case when p.gender = 'f' then rt.title_f else rt.title_m end from region_lords l join region_titles rt on rt.region = l.region where l.id = p.id),
    (select l.region from region_lords l where l.id = p.id),
    p.family_code in (select code from top_family),
    (select case when p.gender = 'f' then 'حامية ' else 'حامي ' end || c.name_ar from castles c where c.holder_id = p.id limit 1),
    (select case when p.gender = 'f' then 'سيدة ' else 'سيد ' end || c.name_ar
       from family_heads h join castles c on c.home_family = h.family_code and c.owner_family = h.family_code
       where h.id = p.id and h.family_code = p.family_code limit 1)
  from players p $$;
grant execute on function player_honors() to anon, authenticated;

create or replace function region_lords_list()
returns table(ord int, region text, title text, id uuid, name text, family_code text, family_name text, gender text)
language sql stable security definer set search_path = public as $$
  with r(ord, region) as (values (1, 'الشمال'), (2, 'وادي آرن'), (3, 'أراضي الغرب'), (4, 'منطقة المرعى'), (5, 'أراضي الثالوث'), (6, 'جزر الحديد'), (7, 'أراضي العاصفة'), (8, 'دورن'))
  select r.ord, r.region, case when p.gender = 'f' then rt.title_f else rt.title_m end, p.id, p.username, p.family_code, f.name_ar, p.gender
  from r join region_titles rt on rt.region = r.region
  left join region_lords l on l.region = r.region
  left join profiles p on p.id = l.id and not p.banned
  left join families f on f.code = p.family_code
  order by r.ord $$;

CREATE OR REPLACE FUNCTION public.claim_castle(p_castle integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; c castles; mydef bigint; hdef bigint;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family is distinct from me.family_code then raise exception 'هذه القلعة ليست لعائلتك'; end if;
  if c.holder_id = me.id then raise exception 'أنت حامي هذه القلعة بالفعل'; end if;
  if exists (select 1 from castles where holder_id = me.id) then raise exception 'أنت تحمي قلعة أخرى، تخلَّ عنها أولاً'; end if;
  if c.holder_id is not null then
    select (army_power(me.id)).def into mydef;
    select (army_power(c.holder_id)).def into hdef;
    if mydef <= hdef then raise exception 'حامي القلعة الحالي أقوى منك في الدفاع'; end if;
  end if;
  update castles set holder_id = me.id where id = p_castle;
  insert into news (body, kind) values (me.username || case when me.gender = 'f' then ' أصبحت حامية ' else ' أصبح حامي ' end || c.name_ar, 'castle');
end $function$;

CREATE OR REPLACE FUNCTION public.attack_castle_core(p_castle integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; c castles; h profiles; a bigint; d bigint; ar numeric; dr numeric; ratio numeric;
        won boolean; loot bigint := 0; al jsonb; dl jsonb := '{}'::jsonb; cost bigint := gs('attack_cost');
        fam_castles int; owner_name text; defender_label text;
begin
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family = me.family_code then raise exception 'هذه القلعة لعائلتك'; end if;
  select count(*) into fam_castles from castles where owner_family = me.family_code;
  if fam_castles >= family_castle_cap(me.family_code) then raise exception 'بلغت عائلتك حدّها من القلاع الآن (%)، ويزيد الحد كلما كثر أفرادها', fam_castles; end if;
  if (select count(*) from battles where attacker_id = me.id and created_at > now() - interval '1 day') >= gs('attacks_per_day') then
    raise exception 'وصلت إلى الحد اليومي: % هجمات في اليوم', gs('attacks_per_day')::int;
  end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف % نجمة، وخزينتك لا تكفي', cost; end if;

  select (army_power(me.id)).atk into a;
  if a = 0 then raise exception 'ليس لديك جيش'; end if;
  select name_ar into owner_name from families where code = c.owner_family;

  if c.holder_id is not null and not lord_is_away(c.holder_id) then
    select * into h from profiles where id = c.holder_id for update;
    select (army_power(h.id)).def * 1.25 into d;
    defender_label := h.username;
  else
    d := castle_garrison();
    defender_label := 'حرس ' || coalesce(owner_name, c.name_ar) || case when c.holder_id is not null then ' (حاميها غائب)' else '' end;
  end if;

  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  ar := a * (0.85 + random() * 0.30);
  dr := d * (0.85 + random() * 0.30);
  won := ar > dr;
  ratio := least(ar, dr) / greatest(ar, dr, 1);

  if won then
    al := apply_losses(me.id, 0.15 * ratio);
    if h.id is not null then
      loot := floor(h.treasury_stars * gs('loot_pct') / 100);
      update profiles set treasury_stars = treasury_stars - loot where id = h.id;
      update profiles set treasury_stars = treasury_stars + loot where id = me.id;
      dl := apply_losses(h.id, 0.15 + 0.15 * ratio);
      perform inf_tag('castle_lost', c.name_ar);
      perform inf_tag('castle_lost', c.name_ar);
      perform add_influence(h.id, -gs('inf_castle_lost')::bigint);
    end if;
    update castles set holder_id = null where holder_id = me.id and id <> c.id;  -- ينتقل السيد إلى قلعته الجديدة
    update castles set owner_family = me.family_code, holder_id = me.id, captured_at = now() where id = c.id;
    perform inf_tag('castle_take', c.name_ar);
    perform inf_tag('castle_take', c.name_ar);
    perform add_influence(me.id, gs('inf_castle_take')::bigint);
    insert into news (body, kind) values (me.username || case when me.gender = 'f' then ' استولت على ' else ' استولى على ' end
      || c.name_ar || ' من ' || coalesce(owner_name, 'حاميتها'), 'castle');
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    perform inf_tag('castle_fail', c.name_ar);
    perform inf_tag('castle_fail', c.name_ar);
    perform add_influence(me.id, -gs('inf_castle_fail')::bigint);
    if h.id is not null then
      dl := apply_losses(h.id, 0.15 * ratio);
      perform inf_tag('castle_hold', c.name_ar);
      perform inf_tag('castle_hold', c.name_ar);
      perform add_influence(h.id, gs('inf_castle_hold')::bigint);
    end if;
    insert into news (body, kind) values (defender_label || ' صدّ هجوم ' || me.username || ' على ' || c.name_ar, 'castle');
  end if;

  if not won and exists (select 1 from castles where holder_id = me.id) and gs('lord_away_hours') > 0 then
    update profiles set lord_away_until = now() + make_interval(hours => gs('lord_away_hours')::int) where id = me.id;
  end if;
  insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won,
                       attack_power, defense_power, loot_stars, attacker_losses, defender_losses)
  values (me.id, h.id, me.username, defender_label || ' (' || c.name_ar || ')', won, round(ar), round(dr), loot, al, dl);

  return json_build_object('won', won, 'loot', loot, 'attack', round(ar), 'defense', round(dr),
                           'attacker_losses', al, 'defender_losses', dl, 'castle', c.name_ar);
end $function$;


-- ===== تحالف العائلة =====
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('alliance_min', 10, 'أقل عدد أفراد لافتتاح تحالف العائلة (أكثر من)', 'war', 30, 1, 100)
on conflict (key) do nothing;
create table if not exists family_alliances (family_code text primary key, opened_by uuid references profiles(id) on delete set null, opened_at timestamptz not null default now());
create table if not exists alliance_messages (id bigserial primary key, family_code text not null, user_id uuid references profiles(id) on delete set null, body text not null, created_at timestamptz not null default now());
create index if not exists alliance_messages_fam on alliance_messages(family_code, id desc);
create table if not exists alliance_reads (user_id uuid references profiles(id) on delete cascade, family_code text, last_id bigint not null default 0, primary key (user_id, family_code));
alter table family_alliances enable row level security; alter table alliance_messages enable row level security; alter table alliance_reads enable row level security;

create or replace function alliance_name(p_family text) returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select 'أبناء ' || c.name_ar from castles c where c.home_family = p_family order by c.sort limit 1),
                  'مجلس ' || (select name_ar from families where code = p_family)) $$;

create or replace function my_alliance() returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; hid uuid; n int; r json;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin or me.family_code is null then return null; end if;
  hid := family_head_id(me.family_code);
  select count(*) into n from profiles where family_code = me.family_code and not is_admin and not banned;
  select json_build_object('family_code', me.family_code, 'family_name', (select name_ar from families where code = me.family_code),
    'name', alliance_name(me.family_code), 'members', n, 'min', gs('alliance_min'),
    'opened', exists (select 1 from family_alliances where family_code = me.family_code),
    'head', (select json_build_object('id', p.id, 'name', p.username, 'gender', p.gender) from profiles p where p.id = hid),
    'am_head', hid = me.id,
    'unread', (select count(*) from alliance_messages m where m.family_code = me.family_code and m.id > coalesce((select last_id from alliance_reads where user_id = me.id and family_code = me.family_code), 0) and m.user_id is distinct from me.id),
    'castles', (select coalesce(json_agg(json_build_object('id', c.id, 'name', c.name_ar, 'seat', c.home_family = me.family_code, 'holder_id', c.holder_id,
                 'holder', (select username from profiles where id = c.holder_id)) order by (c.home_family = me.family_code) desc, c.sort), '[]'::json) from castles c where c.owner_family = me.family_code),
    'list', (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'gender', p.gender, 'head', p.id = hid,
                 'castle', (select name_ar from castles where holder_id = p.id limit 1)) order by p.influence desc, p.created_at), '[]'::json)
             from profiles p where p.family_code = me.family_code and not p.is_admin and not p.banned)) into r;
  return r;
end $$;

create or replace function alliance_open() returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; n int;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'لا يفتتح التحالف إلا سيد العائلة'; end if;
  select count(*) into n from profiles where family_code = me.family_code and not is_admin and not banned;
  if n <= gs('alliance_min') then raise exception 'يُفتتح التحالف حين يزيد أفراد العائلة على %', gs('alliance_min')::int; end if;
  insert into family_alliances (family_code, opened_by) values (me.family_code, me.id) on conflict do nothing;
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, null,
    case when me.gender = 'f' then 'افتتحت ' else 'افتتح ' end || me.username || ' تحالف «' || alliance_name(me.family_code) || '».');
end $$;

create or replace function alliance_feed(p_family text default null, p_before bigint default null) returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; fam text; hid uuid; r json; mx bigint;
begin
  select * into me from profiles where id = auth.uid();
  if not found then raise exception 'غير مسموح'; end if;
  fam := case when me.is_admin then p_family else me.family_code end;
  if fam is null then return '[]'::json; end if;
  if not me.is_admin and not exists (select 1 from family_alliances where family_code = fam) then return '[]'::json; end if;
  hid := family_head_id(fam);
  select coalesce(json_agg(x order by x.id), '[]'::json), max(x.id) into r, mx from (
    select m.id, m.user_id, m.body, m.created_at, p.username name, p.gender, m.user_id = hid is_head
    from alliance_messages m left join profiles p on p.id = m.user_id
    where m.family_code = fam and (p_before is null or m.id < p_before) order by m.id desc limit 120) x;
  if not me.is_admin and mx is not null and p_before is null then
    insert into alliance_reads (user_id, family_code, last_id) values (me.id, fam, mx)
      on conflict (user_id, family_code) do update set last_id = greatest(alliance_reads.last_id, excluded.last_id);
  end if;
  return r;
end $$;

create or replace function alliance_send(p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  if not exists (select 1 from family_alliances where family_code = me.family_code) then raise exception 'لم يُفتتح تحالف عائلتك بعد'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 1 or char_length(p_body) > 1000 then raise exception 'الرسالة من حرف إلى 1000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p_body)) > 0) then raise exception 'في رسالتك كلمة غير لائقة'; end if;
  if (select count(*) from alliance_messages where user_id = me.id and created_at > now() - interval '1 hour') >= 40 then raise exception 'تمهّل قليلاً، كتبت رسائل كثيرة في ساعة واحدة'; end if;
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, me.id, p_body);
end $$;

create or replace function alliance_assign(p_castle int, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; c castles; u profiles;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'لا يعيّن حماة القلاع إلا سيد العائلة'; end if;
  select * into c from castles where id = p_castle for update;
  if not found or c.owner_family is distinct from me.family_code then raise exception 'هذه القلعة ليست لعائلتك'; end if;
  if p_user is null then
    update castles set holder_id = null where id = c.id;
    insert into alliance_messages (family_code, user_id, body) values (me.family_code, null, c.name_ar || ' صارت بلا حامٍ بأمر سيد العائلة.');
    return;
  end if;
  select * into u from profiles where id = p_user;
  if not found or u.family_code is distinct from me.family_code or u.banned then raise exception 'هذا اللاعب ليس من عائلتك'; end if;
  update castles set holder_id = null where holder_id = u.id and id <> c.id;
  update castles set holder_id = u.id where id = c.id;
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, null,
    'عيّن سيد العائلة ' || u.username || case when u.gender = 'f' then ' حاميةً لـ' else ' حامياً لـ' end || c.name_ar || '.');
  perform maester_letter(u.id, case when u.gender = 'f' then 'سيدتي، عيّنكِ' else 'سيدي، عيّنك' end || ' سيد عائلتك ' || case when u.gender = 'f' then 'حاميةً' else 'حامياً' end || ' لـ' || c.name_ar || '، فصار جيشك يدافع عنها.');
end $$;

create or replace function alliance_unread() returns int
language sql stable security definer set search_path = public as $$
  select count(*)::int from alliance_messages m join profiles me on me.id = auth.uid()
  where m.family_code = me.family_code and m.user_id is distinct from me.id
    and m.id > coalesce((select last_id from alliance_reads where user_id = me.id and family_code = me.family_code), 0)
    and exists (select 1 from family_alliances a where a.family_code = me.family_code) $$;

create or replace function admin_alliances() returns table(family_code text, name text, family_name text, members bigint, messages bigint, last_at timestamptz, opened_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select a.family_code, alliance_name(a.family_code), f.name_ar,
    (select count(*) from profiles p where p.family_code = a.family_code and not p.is_admin and not p.banned),
    (select count(*) from alliance_messages m where m.family_code = a.family_code and m.user_id is not null),
    (select max(created_at) from alliance_messages m where m.family_code = a.family_code), a.opened_at
  from family_alliances a join families f on f.code = a.family_code order by 6 desc nulls last;
end $$;
grant execute on function my_alliance(), alliance_open(), alliance_feed(text, bigint), alliance_send(text), alliance_assign(int, uuid), alliance_unread(), admin_alliances() to authenticated;
select refresh_region_lords();
select 'تم' as "سيد العائلة والتحالف";

-- ===== انهيار التحالف عند خسارة المقر الرئيسي =====
create or replace function alliance_open() returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; n int;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'لا يفتتح التحالف إلا سيد العائلة'; end if;
  if not exists (select 1 from castles where home_family = me.family_code and owner_family = me.family_code) then
    raise exception 'لا يُفتتح التحالف إلا والعائلة تملك مقرها الرئيسي'; end if;
  select count(*) into n from profiles where family_code = me.family_code and not is_admin and not banned;
  if n <= gs('alliance_min') then raise exception 'يُفتتح التحالف حين يزيد أفراد العائلة على %', gs('alliance_min')::int; end if;
  insert into family_alliances (family_code, opened_by) values (me.family_code, me.id) on conflict do nothing;
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, null,
    case when me.gender = 'f' then 'افتتحت ' else 'افتتح ' end || me.username || ' تحالف «' || alliance_name(me.family_code) || '».');
end $$;

create or replace function alliance_collapse() returns trigger
language plpgsql security definer set search_path = public as $$
declare nm text; r record; m uuid := maester_id(); conq text;
begin
  if old.home_family is not null and old.owner_family = old.home_family and new.owner_family is distinct from old.home_family
     and exists (select 1 from family_alliances where family_code = old.home_family) then
    nm := alliance_name(old.home_family);
    select name_ar into conq from families where code = new.owner_family;
    delete from family_alliances where family_code = old.home_family;
    insert into alliance_messages (family_code, user_id, body) values (old.home_family, null, 'انهار تحالف «' || nm || '» بسقوط ' || old.name_ar || '.');
    for r in select id from profiles where family_code = old.home_family and not is_admin and not banned loop
      insert into direct_messages (from_id, to_id, body) values (m, r.id, '§fall:' || jsonb_build_object('family', old.home_family, 'name', nm, 'castle', old.name_ar, 'by', conq)::text);
    end loop;
  end if;
  return new;
end $$;
drop trigger if exists trg_alliance_collapse on castles;
create trigger trg_alliance_collapse after update of owner_family on castles for each row execute function alliance_collapse();

create or replace function my_alliance() returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; hid uuid; n int; r json;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin or me.family_code is null then return null; end if;
  hid := family_head_id(me.family_code);
  select count(*) into n from profiles where family_code = me.family_code and not is_admin and not banned;
  select json_build_object('family_code', me.family_code, 'family_name', (select name_ar from families where code = me.family_code),
    'name', alliance_name(me.family_code), 'members', n, 'min', gs('alliance_min'),
    'seat', (select name_ar from castles where home_family = me.family_code order by sort limit 1),
    'seat_owned', exists (select 1 from castles where home_family = me.family_code and owner_family = me.family_code),
    'opened', exists (select 1 from family_alliances where family_code = me.family_code),
    'head', (select json_build_object('id', p.id, 'name', p.username, 'gender', p.gender) from profiles p where p.id = hid),
    'am_head', hid = me.id,
    'unread', (select count(*) from alliance_messages m where m.family_code = me.family_code and m.id > coalesce((select last_id from alliance_reads where user_id = me.id and family_code = me.family_code), 0) and m.user_id is distinct from me.id),
    'castles', (select coalesce(json_agg(json_build_object('id', c.id, 'name', c.name_ar, 'seat', c.home_family = me.family_code, 'holder_id', c.holder_id,
                 'holder', (select username from profiles where id = c.holder_id)) order by (c.home_family = me.family_code) desc, c.sort), '[]'::json) from castles c where c.owner_family = me.family_code),
    'list', (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'gender', p.gender, 'head', p.id = hid,
                 'castle', (select name_ar from castles where holder_id = p.id limit 1)) order by p.influence desc, p.created_at), '[]'::json)
             from profiles p where p.family_code = me.family_code and not p.is_admin and not p.banned)) into r;
  return r;
end $$;
select 'تم' as "انهيار التحالف";
