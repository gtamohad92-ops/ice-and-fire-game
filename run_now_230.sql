-- ===== التحالفات الحرة: تحالف يؤسسه اللاعبون من أي عائلة (شغّل run_now_228 قبله) =====

insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('fa_on', 1, 'التحالفات الحرة مفعّلة (1 نعم، 0 لا)', 'falliance', 1, 0, 1),
  ('fa_cost', 343, 'رسوم تأسيس التحالف الحر (نجوم)', 'falliance', 2, 0, 100000),
  ('fa_min', 3, 'أقل عدد لأعضاء التحالف الحر (مع المؤسس)', 'falliance', 3, 2, 20),
  ('fa_max', 5, 'أكثر عدد لأعضاء التحالف الحر (مع المؤسس)', 'falliance', 4, 2, 50),
  ('fa_cool_h', 48, 'ساعات الانتظار بعد الخروج من تحالف قبل دخول غيره', 'falliance', 5, 0, 720),
  ('fa_grace_h', 48, 'ساعات المهلة لإكمال العدد قبل حل التحالف', 'falliance', 6, 1, 720),
  ('fa_inactive_days', 7, 'أيام الغياب التي يُخرج بعدها العضو تلقائياً', 'falliance', 7, 1, 90),
  ('fa_rename_days', 7, 'أيام بين كل تغيير لاسم التحالف', 'falliance', 8, 0, 90),
  ('fa_camp_gap_h', 12, 'ساعات بين حملة التحالف والتي بعدها', 'falliance', 9, 0, 240),
  ('fa_camp_same_h', 24, 'ساعات قبل حملة ثانية على الهدف نفسه', 'falliance', 10, 0, 720),
  ('fa_send_pct', 20, 'أقصى ما يرسله العضو من جنود في اليوم (% من قوة جيشه)', 'falliance', 11, 0, 100),
  ('fa_recv_pct', 50, 'أقصى ما يستقبله العضو من جنود في اليوم (% من قوة جيشه)', 'falliance', 12, 0, 1000),
  ('fa_support_h', 24, 'ساعات بقاء جنود الدعم عند العضو قبل عودتهم', 'falliance', 13, 1, 240),
  ('fa_support_pct', 100, 'أقصى دعم يستقبله العضو (% من قوة جيشه)', 'falliance', 14, 0, 1000),
  ('attack_loss_mult', 2, 'مضاعف خسائر المهاجم إذا خسر المعركة', 'battles', 90, 1, 5)
on conflict (key) do nothing;

create table if not exists free_alliances (
  id bigserial primary key,
  name text not null,
  leader_id uuid references profiles(id) on delete set null,
  founder_id uuid references profiles(id) on delete set null,
  max_members int,
  created_at timestamptz not null default now(),
  renamed_at timestamptz,
  under_since timestamptz,
  dissolved_at timestamptz,
  dissolved_note text);
create unique index if not exists free_alliances_name on free_alliances (lower(name)) where dissolved_at is null;
alter table free_alliances enable row level security;

create table if not exists fa_members (
  user_id uuid primary key references profiles(id) on delete cascade,
  alliance_id bigint not null references free_alliances(id) on delete cascade,
  joined_at timestamptz not null default now());
create index if not exists fa_members_al on fa_members (alliance_id);
alter table fa_members enable row level security;

create table if not exists fa_invites (
  id bigserial primary key,
  alliance_id bigint not null references free_alliances(id) on delete cascade,
  user_id uuid not null references profiles(id) on delete cascade,
  kind text not null check (kind in ('invite', 'request')),
  status text not null default 'open' check (status in ('open', 'accepted', 'declined', 'cancelled')),
  by_id uuid references profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  answered_at timestamptz);
create index if not exists fa_invites_open on fa_invites (user_id, status);
alter table fa_invites enable row level security;

create table if not exists fa_messages (
  id bigserial primary key,
  alliance_id bigint not null references free_alliances(id) on delete cascade,
  user_id uuid references profiles(id) on delete set null,
  body text not null,
  created_at timestamptz not null default now());
create index if not exists fa_messages_al on fa_messages (alliance_id, id desc);
alter table fa_messages enable row level security;

create table if not exists fa_reads (
  user_id uuid primary key references profiles(id) on delete cascade,
  last_id bigint not null default 0);
alter table fa_reads enable row level security;

create table if not exists fa_cool (
  user_id uuid primary key references profiles(id) on delete cascade,
  until timestamptz not null);
alter table fa_cool enable row level security;

create table if not exists fa_aid (
  id bigserial primary key,
  alliance_id bigint references free_alliances(id) on delete set null,
  from_id uuid references profiles(id) on delete set null,
  to_id uuid references profiles(id) on delete set null,
  kind text not null,
  payload jsonb not null default '{}'::jsonb,
  power bigint not null default 0,
  created_at timestamptz not null default now());
create index if not exists fa_aid_from on fa_aid (from_id, created_at desc);
create index if not exists fa_aid_to on fa_aid (to_id, created_at desc);
alter table fa_aid enable row level security;

create table if not exists fa_support (
  id bigserial primary key,
  alliance_id bigint references free_alliances(id) on delete set null,
  from_id uuid references profiles(id) on delete cascade,
  to_id uuid references profiles(id) on delete cascade,
  units jsonb not null,
  snap jsonb not null,
  power bigint not null default 0,
  created_at timestamptz not null default now(),
  ends_at timestamptz not null,
  status text not null default 'active',
  returned jsonb,
  returned_at timestamptz,
  reason text);
create index if not exists fa_support_to on fa_support (to_id) where status = 'active';
create index if not exists fa_support_from on fa_support (from_id) where status = 'active';
alter table fa_support enable row level security;

alter table campaigns add column if not exists fa_id bigint references free_alliances(id) on delete set null;

-- ===== أدوات =====
create or replace function fa_of(p_user uuid) returns bigint language sql stable security definer set search_path = public as $$
  select m.alliance_id from fa_members m join free_alliances a on a.id = m.alliance_id and a.dissolved_at is null where m.user_id = p_user $$;

create or replace function fa_same(p_a uuid, p_b uuid) returns boolean language sql stable security definer set search_path = public as $$
  select p_a is not null and p_b is not null and fa_of(p_a) is not null and fa_of(p_a) = fa_of(p_b) $$;

create or replace function fa_count(p_al bigint) returns int language sql stable security definer set search_path = public as $$
  select count(*)::int from fa_members where alliance_id = p_al $$;

create or replace function fa_cap(p_al bigint) returns int language sql stable security definer set search_path = public as $$
  select coalesce((select max_members from free_alliances where id = p_al), gs('fa_max')::int) $$;

create or replace function fa_ready(p_al bigint) returns boolean language sql stable security definer set search_path = public as $$
  select fa_count(p_al) >= gs('fa_min') $$;

create or replace function fa_name_of(p_al bigint) returns text language sql stable security definer set search_path = public as $$
  select name from free_alliances where id = p_al $$;

-- قوة الجنود التي يملكها اللاعب نفسه (دون جنود الدعم عنده، ودون التنين والجواسيس وحراس المراقبة)
create or replace function fa_loaned(p_user uuid, p_unit text) returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(sum((s.units->>p_unit)::bigint), 0)::bigint from fa_support s where s.to_id = p_user and s.status = 'active' $$;

create or replace function fa_own_qty(p_user uuid, p_unit text) returns bigint language sql stable security definer set search_path = public as $$
  select greatest(0, coalesce((select quantity from armies where user_id = p_user and unit = p_unit), 0) - fa_loaned(p_user, p_unit))::bigint $$;

create or replace function fa_power(p_user uuid) returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(sum(fa_own_qty(p_user, u.code) * (u.attack + u.defense)), 0)::bigint
  from units u where u.code not in ('dragon', 'spies', 'watchmen') $$;

create or replace function fa_hosting(p_user uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from fa_support where to_id = p_user and status = 'active') $$;

create or replace function fa_sys(p_al bigint, p_body text) returns void language sql security definer set search_path = public as $$
  insert into fa_messages (alliance_id, user_id, body) values (p_al, null, p_body) $$;

create or replace function fa_letter_all(p_al bigint, p_body text, p_except uuid default null) returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select user_id from fa_members where alliance_id = p_al and user_id is distinct from p_except loop
    perform maester_letter(r.user_id, p_body);
  end loop;
end $$;

create or replace function fa_name_ok(p_name text, p_except bigint default null) returns text language plpgsql stable security definer set search_path = public as $$
declare n text := regexp_replace(trim(coalesce(p_name, '')), '\s+', ' ', 'g');
begin
  if char_length(n) < 3 or char_length(n) > 25 then raise exception 'اسم التحالف من 3 إلى 25 حرفاً'; end if;
  if n !~ '^[ء-يًٌٍَُِّْـٰٱ٠-٩ڤپچگ ]+$' then raise exception 'اسم التحالف بالعربية فقط'; end if;
  if exists (select 1 from families f where regexp_replace(n, '^آل ', '') = regexp_replace(f.name_ar, '^آل ', '')) then
    raise exception 'لا يكون اسم التحالف اسم عائلة من عائلات الممالك'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(n)) > 0) then raise exception 'في الاسم كلمة غير لائقة'; end if;
  if exists (select 1 from free_alliances where dissolved_at is null and lower(name) = lower(n) and id is distinct from p_except) then
    raise exception 'هذا الاسم لتحالف قائم، فاختر غيره'; end if;
  return n;
end $$;

create or replace function fa_cool_check(p_user uuid) returns void language plpgsql stable security definer set search_path = public as $$
declare u timestamptz;
begin
  select until into u from fa_cool where user_id = p_user and until > now();
  if u is not null then raise exception 'خرجت من تحالف قريباً، فلا تدخل تحالفاً آخر إلا بعد %', wait_txt(u); end if;
end $$;

-- ===== جنود الدعم: إعادتهم بقدر ما بقي منهم =====
create or replace function fa_support_return(p_id bigint, p_reason text) returns jsonb language plpgsql security definer set search_path = public as $$
declare s fa_support; k text; l bigint; snapv bigint; cur bigint; back bigint; res jsonb := '{}'::jsonb; lost jsonb := '{}'::jsonb; o record;
begin
  select * into s from fa_support where id = p_id and status = 'active' for update;
  if not found then return null; end if;
  for k, l in select key, value::bigint from jsonb_each_text(s.units) loop
    snapv := greatest(1, coalesce((s.snap->>k)::bigint, l));
    select coalesce(quantity, 0) into cur from armies where user_id = s.to_id and unit = k for update;
    cur := coalesce(cur, 0);
    back := least(l, cur, floor(l::numeric * cur / snapv)::bigint);
    if back > 0 then
      update armies set quantity = quantity - back where user_id = s.to_id and unit = k;
      insert into armies (user_id, unit, quantity) values (s.from_id, k, back)
        on conflict (user_id, unit) do update set quantity = armies.quantity + excluded.quantity;
      res := res || jsonb_build_object(k, back);
    end if;
    if l - back > 0 then lost := lost || jsonb_build_object(k, l - back); end if;
    -- بقية الدعم عند العضو نفسه تُحسب من جديد
    for o in select id from fa_support where to_id = s.to_id and status = 'active' and id <> s.id and units ? k loop
      update fa_support set snap = jsonb_set(snap, array[k], to_jsonb(greatest(1, coalesce((snap->>k)::bigint, 1) - l))) where id = o.id;
    end loop;
  end loop;
  update fa_support set status = 'returned', returned = res, returned_at = now(), reason = p_reason where id = s.id;
  if s.alliance_id is not null and exists (select 1 from free_alliances where id = s.alliance_id and dissolved_at is null) then
    perform fa_sys(s.alliance_id, 'عاد جنود ' || coalesce((select username from profiles where id = s.from_id), '') || ' من دعم '
      || coalesce((select username from profiles where id = s.to_id), '') || case when lost <> '{}'::jsonb then '، وسقط منهم بعضهم في القتال' else '' end || '.');
  end if;
  return jsonb_build_object('back', res, 'lost', lost);
end $$;

create or replace function fa_support_return_user(p_user uuid, p_reason text) returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from fa_support where status = 'active' and (to_id = p_user or from_id = p_user) order by id loop
    perform fa_support_return(r.id, p_reason);
  end loop;
end $$;

-- ===== الخروج والحل ونقل القيادة =====
create or replace function fa_after_change(p_al bigint) returns void language plpgsql security definer set search_path = public as $$
declare a free_alliances; n int;
begin
  select * into a from free_alliances where id = p_al and dissolved_at is null for update;
  if not found then return; end if;
  n := fa_count(p_al);
  if n = 0 then
    update free_alliances set dissolved_at = now(), dissolved_note = 'لم يبقَ فيه أحد' where id = p_al;
    update fa_invites set status = 'cancelled', answered_at = now() where alliance_id = p_al and status = 'open';
    return;
  end if;
  if a.leader_id is null or not exists (select 1 from fa_members where user_id = a.leader_id and alliance_id = p_al) then
    perform fa_pass_lead(p_al, null);
  end if;
  if n >= gs('fa_min') then
    if a.under_since is not null then update free_alliances set under_since = null where id = p_al; end if;
  elsif a.under_since is null then
    update free_alliances set under_since = now() where id = p_al;
    perform fa_sys(p_al, 'نقص التحالف عن ' || gs('fa_min')::int || ' أعضاء، وأمامه ' || gs('fa_grace_h')::int || ' ساعة ليكمل العدد، وإلا حُلّ.');
  end if;
end $$;

create or replace function fa_pass_lead(p_al bigint, p_to uuid) returns void language plpgsql security definer set search_path = public as $$
declare nid uuid := p_to; u profiles;
begin
  if nid is null then
    select m.user_id into nid from fa_members m join profiles p on p.id = m.user_id
      where m.alliance_id = p_al and not p.banned and not nw_in(p.id) order by m.joined_at limit 1;
    if nid is null then select user_id into nid from fa_members where alliance_id = p_al order by joined_at limit 1; end if;
  end if;
  if nid is null then return; end if;
  update free_alliances set leader_id = nid where id = p_al;
  select * into u from profiles where id = nid;
  perform fa_sys(p_al, 'صار' || case when u.gender = 'f' then 'ت ' else ' ' end || u.username || ' قائد' || case when u.gender = 'f' then 'ة' else '' end || ' التحالف.');
  perform fa_letter_all(p_al, 'صار' || case when u.gender = 'f' then 'ت ' else ' ' end || u.username || ' قائد' || case when u.gender = 'f' then 'ة' else '' end || ' تحالف «' || fa_name_of(p_al) || '».', nid);
  perform maester_letter(nid, 'انتقلت إليك قيادة تحالف «' || fa_name_of(p_al) || '»، فصار لك أن تدعو الأعضاء وتقبل طلباتهم، وأن تقود حملات التحالف.');
end $$;

create or replace function fa_remove_member(p_user uuid, p_cool boolean, p_reason text) returns void language plpgsql security definer set search_path = public as $$
declare al bigint := fa_of(p_user);
begin
  if al is null then return; end if;
  perform fa_support_return_user(p_user, p_reason);
  delete from fa_members where user_id = p_user;
  if p_cool and gs('fa_cool_h') > 0 then
    insert into fa_cool (user_id, until) values (p_user, now() + make_interval(hours => gs('fa_cool_h')::int))
      on conflict (user_id) do update set until = excluded.until;
  end if;
  perform fa_after_change(al);
end $$;

create or replace function fa_dissolve_core(p_al bigint, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare r record; nm text := fa_name_of(p_al);
begin
  for r in select user_id from fa_members where alliance_id = p_al loop
    perform fa_support_return_user(r.user_id, 'حُلّ التحالف');
    perform maester_letter(r.user_id, 'حُلّ تحالف «' || nm || '»' || coalesce('، ' || p_note, '') || '. ولك أن تدخل تحالفاً آخر متى شئت.');
  end loop;
  perform fa_sys(p_al, 'حُلّ التحالف' || coalesce('، ' || p_note, '') || '.');
  delete from fa_members where alliance_id = p_al;
  update fa_invites set status = 'cancelled', answered_at = now() where alliance_id = p_al and status = 'open';
  update free_alliances set dissolved_at = now(), dissolved_note = p_note where id = p_al;
end $$;

-- ===== أفعال اللاعبين =====
create or replace function fa_me() returns profiles language plpgsql security definer set search_path = public as $$
declare me profiles;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  if gs('fa_on') <> 1 then raise exception 'التحالفات الحرة موقوفة الآن'; end if;
  return me;
end $$;

create or replace function fa_found(p_name text) returns bigint language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); n text; cost bigint := gs('fa_cost'); aid bigint;
begin
  perform nw_guard();
  if fa_of(me.id) is not null then raise exception 'أنت عضو في تحالف حر، فاخرج منه أولاً'; end if;
  perform fa_cool_check(me.id);
  n := fa_name_ok(p_name);
  select * into me from profiles where id = me.id for update;
  if me.treasury_stars < cost then raise exception 'تأسيس التحالف يكلف % نجمة، وخزينتك لا تكفي', cost; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  insert into free_alliances (name, leader_id, founder_id, under_since) values (n, me.id, me.id, now()) returning id into aid;
  insert into fa_members (user_id, alliance_id) values (me.id, aid);
  update fa_invites set status = 'cancelled', answered_at = now() where user_id = me.id and status = 'open';
  perform fa_sys(aid, case when me.gender = 'f' then 'أسست ' else 'أسس ' end || me.username || ' تحالف «' || n || '». ادعُ '
    || (gs('fa_min')::int - 1) || ' على الأقل خلال ' || gs('fa_grace_h')::int || ' ساعة ليكتمل التحالف.');
  return aid;
end $$;

create or replace function fa_rename(p_name text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); a free_alliances; n text;
begin
  select * into a from free_alliances where id = fa_of(me.id) for update;
  if a.id is null then raise exception 'لست في تحالف حر'; end if;
  if a.leader_id <> me.id then raise exception 'لا يغيّر الاسم إلا قائد التحالف'; end if;
  if a.renamed_at is not null and a.renamed_at > now() - make_interval(days => gs('fa_rename_days')::int) then
    raise exception 'لا يتغير الاسم إلا مرة كل % أيام، والتغيير القادم بعد %', gs('fa_rename_days')::int, wait_txt(a.renamed_at + make_interval(days => gs('fa_rename_days')::int)); end if;
  n := fa_name_ok(p_name, a.id);
  update free_alliances set name = n, renamed_at = now() where id = a.id;
  perform fa_sys(a.id, 'تغيّر اسم التحالف من «' || a.name || '» إلى «' || n || '».');
end $$;

create or replace function fa_invite(p_user uuid) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); a free_alliances; u profiles;
begin
  perform nw_guard();
  select * into a from free_alliances where id = fa_of(me.id);
  if a.id is null then raise exception 'لست في تحالف حر'; end if;
  if a.leader_id <> me.id then raise exception 'لا يدعو الأعضاء إلا قائد التحالف'; end if;
  if fa_count(a.id) >= fa_cap(a.id) then raise exception 'التحالف ممتلئ، ولا شاغر فيه'; end if;
  select * into u from profiles where id = p_user;
  if not found or u.is_admin or u.banned or u.id = me.id then raise exception 'لا تصح دعوة هذا اللاعب'; end if;
  if nw_in(u.id) then raise exception '% في الحرس الليلي على الجدار', u.username; end if;
  if fa_of(u.id) is not null then raise exception '% عضو في تحالف آخر', u.username; end if;
  if exists (select 1 from fa_invites where alliance_id = a.id and user_id = u.id and status = 'open') then raise exception 'بينك وبينه دعوة أو طلب قائم'; end if;
  insert into fa_invites (alliance_id, user_id, kind, by_id) values (a.id, u.id, 'invite', me.id);
  perform fa_sys(a.id, case when me.gender = 'f' then 'دعت ' else 'دعا ' end || me.username || ' ' || u.username || ' إلى التحالف.');
  perform maester_letter(u.id, 'يدعوك ' || me.username || ' إلى تحالف «' || a.name || '». تجد الدعوة في صفحة التحالف الحر، فاقبلها أو ارفضها.');
end $$;

create or replace function fa_request(p_al bigint) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); a free_alliances;
begin
  perform nw_guard();
  if fa_of(me.id) is not null then raise exception 'أنت عضو في تحالف حر'; end if;
  perform fa_cool_check(me.id);
  select * into a from free_alliances where id = p_al and dissolved_at is null;
  if not found then raise exception 'التحالف غير موجود'; end if;
  if fa_count(a.id) >= fa_cap(a.id) then raise exception 'التحالف ممتلئ، ولا شاغر فيه'; end if;
  if exists (select 1 from fa_invites where alliance_id = a.id and user_id = me.id and status = 'open') then raise exception 'بينك وبين هذا التحالف دعوة أو طلب قائم'; end if;
  if (select count(*) from fa_invites where user_id = me.id and kind = 'request' and status = 'open') >= 3 then raise exception 'لك ثلاثة طلبات قائمة، فانتظر الرد عليها'; end if;
  insert into fa_invites (alliance_id, user_id, kind, by_id) values (a.id, me.id, 'request', me.id);
  perform fa_sys(a.id, case when me.gender = 'f' then 'طلبت ' else 'طلب ' end || me.username || ' الانضمام إلى التحالف.');
  if a.leader_id is not null then perform maester_letter(a.leader_id, 'يطلب ' || me.username || ' الانضمام إلى تحالف «' || a.name || '». تجد الطلب في صفحة التحالف، فاقبله أو ارفضه.'); end if;
end $$;

create or replace function fa_answer(p_invite bigint, p_accept boolean) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); iv fa_invites; a free_alliances; u profiles;
begin
  select * into iv from fa_invites where id = p_invite and status = 'open' for update;
  if not found then raise exception 'لا دعوة ولا طلب قائم'; end if;
  select * into a from free_alliances where id = iv.alliance_id and dissolved_at is null for update;
  if not found then update fa_invites set status = 'cancelled', answered_at = now() where id = iv.id; raise exception 'حُلّ هذا التحالف'; end if;
  if iv.kind = 'invite' and iv.user_id <> me.id then raise exception 'هذه الدعوة ليست لك'; end if;
  if iv.kind = 'request' and a.leader_id <> me.id then raise exception 'لا يقبل الطلبات إلا قائد التحالف'; end if;
  select * into u from profiles where id = iv.user_id;
  if not p_accept then
    update fa_invites set status = 'declined', answered_at = now() where id = iv.id;
    perform fa_sys(a.id, case when iv.kind = 'invite' then u.username || ' رفض' || case when u.gender = 'f' then 'ت' else '' end || ' الدعوة.'
      else 'رُفض طلب ' || u.username || '.' end);
    if iv.kind = 'request' then perform maester_letter(u.id, 'لم يُقبل طلبك الانضمام إلى تحالف «' || a.name || '».'); end if;
    return;
  end if;
  if u.banned or u.is_admin then raise exception 'لا يصح ضم هذا اللاعب'; end if;
  if nw_in(u.id) then raise exception '% في الحرس الليلي على الجدار', u.username; end if;
  if fa_of(u.id) is not null then update fa_invites set status = 'cancelled', answered_at = now() where id = iv.id; raise exception '% عضو في تحالف آخر', u.username; end if;
  perform fa_cool_check(u.id);
  if fa_count(a.id) >= fa_cap(a.id) then raise exception 'التحالف ممتلئ، ولا شاغر فيه'; end if;
  insert into fa_members (user_id, alliance_id) values (u.id, a.id);
  update fa_invites set status = 'accepted', answered_at = now() where id = iv.id;
  update fa_invites set status = 'cancelled', answered_at = now() where user_id = u.id and status = 'open' and id <> iv.id;
  perform fa_sys(a.id, 'انضم' || case when u.gender = 'f' then 'ت ' else ' ' end || u.username || ' إلى التحالف.');
  if iv.kind = 'request' then perform maester_letter(u.id, 'قُبل طلبك، فصرت عضواً في تحالف «' || a.name || '».'); end if;
  if fa_count(a.id) >= gs('fa_min') and a.under_since is not null then
    update free_alliances set under_since = null where id = a.id;
    perform fa_sys(a.id, 'اكتمل التحالف، فصار لأعضائه إرسال الموارد والجنود والدعم، وقيادة الحملات.');
  end if;
end $$;

create or replace function fa_cancel(p_invite bigint) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); iv fa_invites;
begin
  select * into iv from fa_invites where id = p_invite and status = 'open' for update;
  if not found then raise exception 'لا دعوة ولا طلب قائم'; end if;
  if not ((iv.kind = 'request' and iv.user_id = me.id) or (iv.kind = 'invite' and (select leader_id from free_alliances where id = iv.alliance_id) = me.id)) then
    raise exception 'غير مسموح'; end if;
  update fa_invites set status = 'cancelled', answered_at = now() where id = iv.id;
end $$;

create or replace function fa_leave() returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id);
begin
  if al is null then raise exception 'لست في تحالف حر'; end if;
  if in_campaign(me.id) then raise exception 'جيشك في حملة قائمة، فلا تخرج حتى تنتهي'; end if;
  perform fa_sys(al, 'خرج' || case when me.gender = 'f' then 'ت ' else ' ' end || me.username || ' من التحالف.');
  perform fa_remove_member(me.id, true, 'خروج العضو');
end $$;

create or replace function fa_kick(p_user uuid) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id); u profiles;
begin
  if al is null or (select leader_id from free_alliances where id = al) <> me.id then raise exception 'لا يُخرج الأعضاء إلا قائد التحالف'; end if;
  if p_user = me.id then raise exception 'لا تُخرج نفسك، بل اخرج من التحالف أو سلّم القيادة'; end if;
  if fa_of(p_user) is distinct from al then raise exception 'ليس عضواً في تحالفك'; end if;
  select * into u from profiles where id = p_user;
  perform fa_sys(al, case when me.gender = 'f' then 'أخرجت ' else 'أخرج ' end || me.username || ' ' || u.username || ' من التحالف.');
  perform maester_letter(u.id, 'أُخرجت من تحالف «' || fa_name_of(al) || '».');
  perform fa_remove_member(u.id, true, 'أُخرج من التحالف');
end $$;

create or replace function fa_transfer(p_user uuid) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id);
begin
  if al is null or (select leader_id from free_alliances where id = al) <> me.id then raise exception 'لا يسلّم القيادة إلا قائد التحالف'; end if;
  if p_user = me.id or fa_of(p_user) is distinct from al then raise exception 'اختر عضواً من تحالفك'; end if;
  if nw_in(p_user) then raise exception 'هذا العضو في الحرس الليلي على الجدار'; end if;
  perform fa_pass_lead(al, p_user);
end $$;

create or replace function fa_dissolve() returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id);
begin
  if al is null or (select leader_id from free_alliances where id = al) <> me.id then raise exception 'لا يحل التحالف إلا قائده'; end if;
  if exists (select 1 from campaigns where fa_id = al and status = 'gathering') then raise exception 'للتحالف حملة قائمة، فلا يُحل حتى تنتهي'; end if;
  perform fa_dissolve_core(al, 'بقرار ' || case when me.gender = 'f' then 'قائدته ' else 'قائده ' end || me.username);
end $$;

create or replace function fa_say(p_body text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id);
begin
  if al is null then raise exception 'لست في تحالف حر'; end if;
  p_body := trim(coalesce(p_body, ''));
  if char_length(p_body) < 1 or char_length(p_body) > 1000 then raise exception 'الرسالة من حرف إلى 1000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p_body)) > 0) then raise exception 'في رسالتك كلمة غير لائقة'; end if;
  if (select count(*) from fa_messages where user_id = me.id and created_at > now() - interval '1 hour') >= 60 then raise exception 'تمهّل قليلاً، كتبت رسائل كثيرة في ساعة واحدة'; end if;
  insert into fa_messages (alliance_id, user_id, body) values (al, me.id, p_body);
end $$;

create or replace function fa_feed(p_before bigint default null) returns json language plpgsql security definer set search_path = public as $$
declare al bigint := fa_of(auth.uid()); mx bigint;
begin
  if al is null then return '[]'::json; end if;
  select max(id) into mx from fa_messages where alliance_id = al;
  if p_before is null and mx is not null then
    insert into fa_reads (user_id, last_id) values (auth.uid(), mx) on conflict (user_id) do update set last_id = greatest(fa_reads.last_id, excluded.last_id);
  end if;
  return coalesce((select json_agg(x order by x.id) from (
    select m.id, m.user_id, p.username name, p.gender, p.family_code, m.body, m.created_at
    from fa_messages m left join profiles p on p.id = m.user_id
    where m.alliance_id = al and (p_before is null or m.id < p_before) order by m.id desc limit 80) x), '[]'::json);
end $$;

create or replace function fa_unread() returns int language sql stable security definer set search_path = public as $$
  select case when fa_of(auth.uid()) is null then 0 else (select count(*)::int from fa_messages m
    where m.alliance_id = fa_of(auth.uid()) and m.user_id is distinct from auth.uid()
      and m.id > coalesce((select last_id from fa_reads where user_id = auth.uid()), 0)) end $$;

-- إرسال الموارد
create or replace function fa_send_res(p_to uuid, p_wood int, p_iron int, p_grain int, p_horses int) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id); u profiles; r player_resources;
        w int := greatest(0, coalesce(p_wood, 0)); i int := greatest(0, coalesce(p_iron, 0)); g int := greatest(0, coalesce(p_grain, 0)); h int := greatest(0, coalesce(p_horses, 0));
        parts text[] := '{}';
begin
  perform nw_guard();
  if al is null then raise exception 'لست في تحالف حر'; end if;
  if not fa_ready(al) then raise exception 'لم يكتمل التحالف بعد، فلا يُرسل فيه شيء حتى يبلغ % أعضاء', gs('fa_min')::int; end if;
  select * into u from profiles where id = p_to;
  if not found or u.id = me.id or fa_of(u.id) is distinct from al then raise exception 'لا تُرسل الموارد إلا لأعضاء تحالفك'; end if;
  if nw_in(u.id) then raise exception '% في الحرس الليلي على الجدار', u.username; end if;
  if w + i + g + h = 0 then raise exception 'اختر ما ترسله'; end if;
  insert into player_resources (user_id) values (me.id) on conflict (user_id) do nothing;
  select * into r from player_resources where user_id = me.id for update;
  if r.wood < w or r.iron < i or r.grain < g or r.horses < h then raise exception 'لا تملك هذا القدر من الموارد'; end if;
  update player_resources set wood = wood - w, iron = iron - i, grain = grain - g, horses = horses - h where user_id = me.id;
  perform add_resources(u.id, w, i, g, h);
  if w > 0 then parts := parts || (w || ' خشب'); end if;
  if i > 0 then parts := parts || (i || ' حديد'); end if;
  if g > 0 then parts := parts || (g || ' حبوب'); end if;
  if h > 0 then parts := parts || (h || ' خيل'); end if;
  insert into fa_aid (alliance_id, from_id, to_id, kind, payload) values (al, me.id, u.id, 'res', jsonb_build_object('wood', w, 'iron', i, 'grain', g, 'horses', h));
  perform fa_sys(al, case when me.gender = 'f' then 'أرسلت ' else 'أرسل ' end || me.username || ' إلى ' || u.username || ': ' || array_to_string(parts, '، ') || '.');
end $$;

-- التحقق من الجنود المرسلة وحساب قوتها
create or replace function fa_units_check(p_from uuid, p_units jsonb) returns bigint language plpgsql stable security definer set search_path = public as $$
declare k text; q bigint; pw bigint := 0; un units;
begin
  if p_units is null or jsonb_typeof(p_units) <> 'object' then raise exception 'اختر الجنود'; end if;
  for k, q in select key, (value)::bigint from jsonb_each_text(p_units) loop
    if q is null or q < 0 then raise exception 'عدد غير صحيح'; end if;
    if q = 0 then continue; end if;
    select * into un from units where code = k;
    if not found or k in ('dragon', 'spies', 'watchmen') then raise exception 'هذه الوحدة لا تُرسل'; end if;
    if fa_own_qty(p_from, k) < q then raise exception 'لا تملك هذا العدد من %', un.name_ar; end if;
    pw := pw + q * (un.attack + un.defense);
  end loop;
  if pw = 0 then raise exception 'اختر الجنود'; end if;
  return pw;
end $$;

create or replace function fa_units_text(p_units jsonb) returns text language sql stable security definer set search_path = public as $$
  select string_agg((value)::bigint || ' ' || u.name_ar, '، ' order by u.sort) from jsonb_each_text(p_units) j join units u on u.code = j.key where (value)::bigint > 0 $$;

create or replace function fa_day_power(p_user uuid, p_dir text) returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(sum(power), 0)::bigint from fa_aid where kind = 'troops' and created_at > now() - interval '1 day'
    and case when p_dir = 'out' then from_id = p_user else to_id = p_user end $$;

-- إرسال الجنود (هدية دائمة)
create or replace function fa_send_troops(p_to uuid, p_units jsonb) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id); u profiles; pw bigint; mypw bigint; upw bigint; k text; q bigint; mx int; have bigint;
begin
  perform nw_guard();
  if al is null then raise exception 'لست في تحالف حر'; end if;
  if not fa_ready(al) then raise exception 'لم يكتمل التحالف بعد، فلا يُرسل فيه شيء حتى يبلغ % أعضاء', gs('fa_min')::int; end if;
  select * into u from profiles where id = p_to;
  if not found or u.id = me.id or fa_of(u.id) is distinct from al then raise exception 'لا تُرسل الجنود إلا لأعضاء تحالفك'; end if;
  if nw_in(u.id) then raise exception '% في الحرس الليلي على الجدار', u.username; end if;
  if in_campaign(me.id) then raise exception 'جيشك محشود في حملة، فلا يتحرك حتى تنتهي'; end if;
  pw := fa_units_check(me.id, p_units);
  mypw := fa_power(me.id); upw := fa_power(u.id);
  if fa_day_power(me.id, 'out') + pw > floor(mypw * gs('fa_send_pct') / 100) then
    raise exception 'لا ترسل في اليوم أكثر من % من قوة جيشك، وبقي لك اليوم ما قوته %', gs('fa_send_pct')::int || '%', greatest(0, floor(mypw * gs('fa_send_pct') / 100) - fa_day_power(me.id, 'out'))::bigint; end if;
  if fa_day_power(u.id, 'in') + pw > floor(upw * gs('fa_recv_pct') / 100) then
    raise exception 'لا يستقبل % في اليوم أكثر من % من قوة جيشه، وبقي له اليوم ما قوته %', u.username, gs('fa_recv_pct')::int || '%', greatest(0, floor(upw * gs('fa_recv_pct') / 100) - fa_day_power(u.id, 'in'))::bigint; end if;
  for k, q in select key, (value)::bigint from jsonb_each_text(p_units) loop
    if q <= 0 then continue; end if;
    select max_per_player into mx from units where code = k;
    select coalesce(quantity, 0) into have from armies where user_id = u.id and unit = k;
    if mx is not null and coalesce(have, 0) + q > mx then raise exception 'لا يملك اللاعب أكثر من % من هذه الوحدة', mx; end if;
    update armies set quantity = quantity - q where user_id = me.id and unit = k;
    insert into armies (user_id, unit, quantity) values (u.id, k, q) on conflict (user_id, unit) do update set quantity = armies.quantity + excluded.quantity;
  end loop;
  insert into fa_aid (alliance_id, from_id, to_id, kind, payload, power) values (al, me.id, u.id, 'troops', p_units, pw);
  perform fa_sys(al, case when me.gender = 'f' then 'أرسلت ' else 'أرسل ' end || me.username || ' جنوداً إلى ' || u.username || ': ' || fa_units_text(p_units) || '.');
  perform maester_letter(u.id, 'وصلتك جنود من ' || me.username || ' في تحالف «' || fa_name_of(al) || '»: ' || fa_units_text(p_units) || '.');
end $$;

-- الدعم العسكري: جنود يقفون مع العضو في الدفاع ثم يعودون
create or replace function fa_support_send(p_to uuid, p_units jsonb) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id); u profiles; pw bigint; upw bigint; cur bigint; k text; q bigint; snap jsonb := '{}'::jsonb; sid bigint; o record;
begin
  perform nw_guard();
  if al is null then raise exception 'لست في تحالف حر'; end if;
  if not fa_ready(al) then raise exception 'لم يكتمل التحالف بعد، فلا يُرسل فيه شيء حتى يبلغ % أعضاء', gs('fa_min')::int; end if;
  select * into u from profiles where id = p_to;
  if not found or u.id = me.id or fa_of(u.id) is distinct from al then raise exception 'لا يُرسل الدعم إلا لأعضاء تحالفك'; end if;
  if nw_in(u.id) then raise exception '% في الحرس الليلي على الجدار', u.username; end if;
  if in_campaign(me.id) then raise exception 'جيشك محشود في حملة، فلا يتحرك حتى تنتهي'; end if;
  pw := fa_units_check(me.id, p_units);
  upw := fa_power(u.id);
  select coalesce(sum(power), 0) into cur from fa_support where to_id = u.id and status = 'active';
  if cur + pw > floor(upw * gs('fa_support_pct') / 100) then
    raise exception 'لا يزيد الدعم عند % على قوة جيشه، وبقي له ما قوته %', u.username, greatest(0, floor(upw * gs('fa_support_pct') / 100) - cur)::bigint; end if;
  for k, q in select key, (value)::bigint from jsonb_each_text(p_units) loop
    if q <= 0 then continue; end if;
    update armies set quantity = quantity - q where user_id = me.id and unit = k;
    insert into armies (user_id, unit, quantity) values (u.id, k, q) on conflict (user_id, unit) do update set quantity = armies.quantity + excluded.quantity;
    snap := snap || jsonb_build_object(k, (select quantity from armies where user_id = u.id and unit = k));
    for o in select id from fa_support where to_id = u.id and status = 'active' and units ? k loop
      update fa_support set snap = jsonb_set(snap, array[k], to_jsonb(coalesce((snap->>k)::bigint, 0) + q)) where id = o.id;
    end loop;
  end loop;
  insert into fa_support (alliance_id, from_id, to_id, units, snap, power, ends_at)
    values (al, me.id, u.id, (select jsonb_object_agg(key, value) from jsonb_each(p_units) where (value)::text::bigint > 0), snap, pw,
            now() + make_interval(hours => gs('fa_support_h')::int)) returning id into sid;
  insert into fa_aid (alliance_id, from_id, to_id, kind, payload, power) values (al, me.id, u.id, 'support', p_units, pw);
  perform fa_sys(al, case when me.gender = 'f' then 'أرسلت ' else 'أرسل ' end || me.username || ' جنوداً لدعم ' || u.username || ' في الدفاع: ' || fa_units_text(p_units)
    || '. يقفون معه حتى أول معركة يُهاجَم فيها، أو ' || gs('fa_support_h')::int || ' ساعة، ثم يعود من بقي منهم.');
  perform maester_letter(u.id, 'وصلك دعم من ' || me.username || ' في تحالف «' || fa_name_of(al) || '»: ' || fa_units_text(p_units)
    || '. يقفون معك في الدفاع حتى أول معركة تُهاجَم فيها، أو ' || gs('fa_support_h')::int || ' ساعة. ولا تهاجم بهم، فهم للدفاع فقط.');
end $$;

create or replace function fa_support_recall(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me();
begin
  if not exists (select 1 from fa_support where id = p_id and status = 'active' and (from_id = me.id or to_id = me.id)) then raise exception 'لا دعم قائم'; end if;
  perform fa_support_return(p_id, case when (select from_id from fa_support where id = p_id) = me.id then 'استدعاه صاحبه' else 'أعاده المدعوم' end);
end $$;

-- أهداف الحملات: القلاع
create or replace function fa_targets() returns json language plpgsql stable security definer set search_path = public as $$
declare me profiles; al bigint;
begin
  select * into me from profiles where id = auth.uid(); al := fa_of(me.id);
  if al is null then return '[]'::json; end if;
  return coalesce((select json_agg(json_build_object('id', c.id, 'name', c.name_ar, 'region', c.region, 'owner', (select name_ar from families where code = c.owner_family),
      'holder', (select username from profiles where id = c.holder_id),
      'block', case when c.owner_family = me.family_code then 'لعائلتك'
                    when c.holder_id is not null and fa_of(c.holder_id) = al then 'يحميها عضو في تحالفك'
                    when exists (select 1 from campaigns where castle_id = c.id and status = 'gathering') then 'عليها حملة أخرى'
                    when exists (select 1 from campaigns where castle_id = c.id and fa_id = al and coalesce(resolved_at, created_at) > now() - make_interval(hours => gs('fa_camp_same_h')::int)) then 'هاجمها تحالفك قريباً' end,
      'mine', c.holder_id is not null and (select family_code from profiles where id = c.holder_id) in (select p.family_code from fa_members m join profiles p on p.id = m.user_id where m.alliance_id = al))
    order by c.region, c.name_ar) from castles c), '[]'::json);
end $$;

-- حملة التحالف الحر: بشروط حملات التحالف نفسها
create or replace function fa_campaign(p_castle integer) returns bigint language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id); a free_alliances; c castles; d json; cost bigint := gs('acamp_cost') + gs('acamp_move'); cid bigint; last_at timestamptz; r record;
begin
  perform assert_open(true);
  perform nw_guard();
  if al is null then raise exception 'لست في تحالف حر'; end if;
  select * into a from free_alliances where id = al;
  if a.leader_id <> me.id then raise exception 'لا يقود حملة التحالف إلا قائده'; end if;
  if not fa_ready(al) then raise exception 'لم يكتمل التحالف بعد، فلا حملات حتى يبلغ % أعضاء', gs('fa_min')::int; end if;
  select * into me from profiles where id = me.id for update;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family = me.family_code then raise exception 'هذه القلعة لعائلتك'; end if;
  if c.holder_id is not null and fa_of(c.holder_id) = al then raise exception 'يحمي هذه القلعة عضو في تحالفك'; end if;
  if exists (select 1 from campaigns where fa_id = al and status = 'gathering') then raise exception 'للتحالف حملة قائمة'; end if;
  select max(coalesce(resolved_at, created_at)) into last_at from campaigns where fa_id = al and status <> 'cancelled';
  if last_at is not null and last_at > now() - make_interval(hours => gs('fa_camp_gap_h')::int) then
    raise exception 'لا يقود التحالف حملة جديدة إلا بعد %', wait_txt(last_at + make_interval(hours => gs('fa_camp_gap_h')::int)); end if;
  select max(coalesce(resolved_at, created_at)) into last_at from campaigns where fa_id = al and castle_id = c.id and status <> 'cancelled';
  if last_at is not null and last_at > now() - make_interval(hours => gs('fa_camp_same_h')::int) then
    raise exception 'هاجم تحالفك هذه القلعة قريباً، فلا يعود إليها إلا بعد %', wait_txt(last_at + make_interval(hours => gs('fa_camp_same_h')::int)); end if;
  if me.created_at > now() - make_interval(days => gs('camp_min_days')::int) then
    raise exception 'لا يقود حملة إلا من مضى على تسجيله % أيام', gs('camp_min_days')::int; end if;
  d := active_decree();
  if d is not null and d->>'kind' = 'truce' and d->>'region' = c.region then raise exception 'هدنة الملك سارية على قلاع %، فلا حملات حتى تنتهي', c.region; end if;
  if (select count(*) from castles where owner_family = me.family_code) >= family_castle_cap(me.family_code) then
    raise exception 'بلغت عائلتك حدّها من القلاع الآن'; end if;
  if in_campaign(me.id) then raise exception 'أنت في حملة قائمة'; end if;
  if fa_hosting(me.id) then raise exception 'عندك جنود دعم للدفاع، فلا تقود حملة حتى يعودوا'; end if;
  if exists (select 1 from campaigns where castle_id = c.id and status = 'gathering') then raise exception 'تُحشد على هذه القلعة حملة أخرى الآن'; end if;
  if exists (select 1 from campaigns where leader_id = me.id and created_at > now() - make_interval(days => gs('camp_cooldown_days')::int)) then
    raise exception 'لا تقود أكثر من حملة كل % أيام', gs('camp_cooldown_days')::int; end if;
  if (army_power(me.id)).atk = 0 then raise exception 'ليس لديك جيش'; end if;
  if me.treasury_stars < cost then raise exception 'إعلان حملة التحالف وتحريك جيشك يكلفان % نجمة، وخزينتك لا تكفي', cost; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  insert into campaigns (castle_id, leader_id, family_code, strikes_at, alliance, fa_id)
    values (c.id, me.id, me.family_code, now() + make_interval(hours => gs('camp_hours')::int), false, al) returning id into cid;
  insert into campaign_members (campaign_id, user_id, status, joined_at) values (cid, me.id, 'joined', now());
  for r in select user_id from fa_members where alliance_id = al and user_id <> me.id loop
    insert into campaign_members (campaign_id, user_id, status) values (cid, r.user_id, 'invited') on conflict do nothing;
  end loop;
  perform fa_sys(al, case when me.gender = 'f' then 'أعلنت ' else 'أعلن ' end || me.username || ' حملة التحالف على ' || c.name_ar || '، وتزحف بعد ' || gs('camp_hours')::int
    || ' ساعات. انضموا إليها من بطاقة الحملة، ومن تُهاجَم عائلته فله أن يعتذر دون عقوبة.');
  perform fa_letter_all(al, 'أعلن قائد تحالف «' || a.name || '» حملة على ' || c.name_ar || '، وتزحف بعد ' || gs('camp_hours')::int || ' ساعات. انضم إليها أو اعتذر من صفحة التحالف الحر.', me.id);
  if c.holder_id is not null then
    perform maester_letter(c.holder_id, 'تُحشد الجيوش على ' || c.name_ar || ' في حملة تحالف «' || a.name || '» بقيادة ' || me.username || '، وتزحف إليها بعد ' || gs('camp_hours')::int || ' ساعات.');
  end if;
  insert into news (body, kind) values ('أعلن تحالف «' || a.name || '» حملة على ' || c.name_ar, 'castle');
  return cid;
end $$;

-- ===== الحالة للاعب =====
create or replace function fa_state() returns json language plpgsql security definer set search_path = public as $$
declare me profiles; al bigint; a free_alliances; mypw bigint;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then return null; end if;
  al := fa_of(me.id);
  select * into a from free_alliances where id = al;
  mypw := fa_power(me.id);
  return json_build_object(
    'on', gs('fa_on') = 1, 'cost', gs('fa_cost'), 'min', gs('fa_min'), 'max', gs('fa_max'), 'cool_h', gs('fa_cool_h'), 'grace_h', gs('fa_grace_h'),
    'support_h', gs('fa_support_h'), 'me', me.id, 'nw', nw_in(me.id),
    'cool_until', (select until from fa_cool where user_id = me.id and until > now()),
    'invites', (select coalesce(json_agg(json_build_object('id', i.id, 'alliance_id', i.alliance_id, 'name', f.name, 'by', (select username from profiles where id = i.by_id),
        'members', fa_count(f.id), 'cap', fa_cap(f.id), 'at', i.created_at) order by i.id desc), '[]'::json)
      from fa_invites i join free_alliances f on f.id = i.alliance_id and f.dissolved_at is null where i.user_id = me.id and i.kind = 'invite' and i.status = 'open'),
    'requests', (select coalesce(json_agg(json_build_object('id', i.id, 'alliance_id', i.alliance_id, 'name', f.name, 'at', i.created_at) order by i.id desc), '[]'::json)
      from fa_invites i join free_alliances f on f.id = i.alliance_id and f.dissolved_at is null where i.user_id = me.id and i.kind = 'request' and i.status = 'open'),
    'alliance', case when al is null then null else json_build_object(
      'id', a.id, 'name', a.name, 'leader_id', a.leader_id, 'am_leader', a.leader_id = me.id, 'created_at', a.created_at,
      'cap', fa_cap(al), 'count', fa_count(al), 'ready', fa_ready(al), 'under_since', a.under_since,
      'dissolve_at', case when a.under_since is not null then a.under_since + make_interval(hours => gs('fa_grace_h')::int) end,
      'rename_at', case when a.renamed_at is not null then a.renamed_at + make_interval(days => gs('fa_rename_days')::int) end,
      'wins', (select count(*) from campaigns where fa_id = al and status = 'won'),
      'losses', (select count(*) from campaigns where fa_id = al and status = 'lost'),
      'my_power', mypw,
      'send_left', greatest(0, floor(mypw * gs('fa_send_pct') / 100) - fa_day_power(me.id, 'out')),
      'members', (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'gender', p.gender, 'family_code', p.family_code,
          'family', (select name_ar from families where code = p.family_code), 'leader', p.id = a.leader_id, 'joined_at', m.joined_at,
          'online', coalesce(p.last_seen, p.created_at) > now() - interval '5 minutes', 'seen', p.last_seen, 'nw', nw_in(p.id),
          'castle', (select name_ar from castles where holder_id = p.id limit 1),
          'recv_left', greatest(0, floor(fa_power(p.id) * gs('fa_recv_pct') / 100) - fa_day_power(p.id, 'in')),
          'support_left', greatest(0, floor(fa_power(p.id) * gs('fa_support_pct') / 100) - (select coalesce(sum(power), 0) from fa_support where to_id = p.id and status = 'active')))
          order by (p.id = a.leader_id) desc, m.joined_at), '[]'::json) from fa_members m join profiles p on p.id = m.user_id where m.alliance_id = al),
      'invites', case when a.leader_id = me.id then (select coalesce(json_agg(json_build_object('id', i.id, 'user_id', i.user_id, 'name', p.username, 'kind', i.kind, 'at', i.created_at,
          'family', (select name_ar from families where code = p.family_code)) order by i.id desc), '[]'::json)
        from fa_invites i join profiles p on p.id = i.user_id where i.alliance_id = al and i.status = 'open') end,
      'support_in', (select coalesce(json_agg(json_build_object('id', s.id, 'from', p.username, 'units', fa_units_text(s.units), 'ends_at', s.ends_at) order by s.id), '[]'::json)
        from fa_support s join profiles p on p.id = s.from_id where s.to_id = me.id and s.status = 'active'),
      'support_out', (select coalesce(json_agg(json_build_object('id', s.id, 'to', p.username, 'units', fa_units_text(s.units), 'ends_at', s.ends_at) order by s.id), '[]'::json)
        from fa_support s join profiles p on p.id = s.to_id where s.from_id = me.id and s.status = 'active'),
      'camp', (select json_build_object('id', cp.id, 'castle', c.name_ar, 'strikes_at', cp.strikes_at, 'leader', (select username from profiles where id = cp.leader_id),
          'my_status', (select status from campaign_members where campaign_id = cp.id and user_id = me.id),
          'family_target', c.owner_family = me.family_code,
          'joined', (select count(*) from campaign_members where campaign_id = cp.id and status = 'joined'))
        from campaigns cp join castles c on c.id = cp.castle_id where cp.fa_id = al and cp.status = 'gathering' order by cp.id desc limit 1),
      'camp_next', greatest((select max(coalesce(resolved_at, created_at)) + make_interval(hours => gs('fa_camp_gap_h')::int) from campaigns where fa_id = al and status <> 'cancelled'), now()),
      'units', (select coalesce(json_agg(json_build_object('code', u.code, 'name', u.name_ar, 'own', fa_own_qty(me.id, u.code), 'pw', u.attack + u.defense) order by u.sort), '[]'::json)
        from units u where u.code not in ('dragon', 'spies', 'watchmen') and fa_own_qty(me.id, u.code) > 0)
    ) end);
end $$;

-- ترتيب التحالفات
create or replace function fa_rank() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(x order by x.wins desc, x.count desc, x.created_at), '[]'::json) from (
    select a.id, a.name, a.created_at, (select username from profiles where id = a.leader_id) leader, fa_count(a.id) count, fa_cap(a.id) cap,
      (select count(*) from campaigns where fa_id = a.id and status = 'won') wins,
      (select count(*) from campaigns where fa_id = a.id and status = 'lost') losses,
      (select status from fa_invites where alliance_id = a.id and user_id = auth.uid() and status = 'open' limit 1) mine_open
    from free_alliances a where a.dissolved_at is null) x $$;

create or replace function fa_find(p_q text) returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(x), '[]'::json) from (
    select p.id, p.username name, (select name_ar from families where code = p.family_code) family
    from profiles p where not p.is_admin and not p.banned and p.id <> auth.uid() and fa_of(p.id) is null and not nw_in(p.id)
      and char_length(trim(coalesce(p_q, ''))) >= 2 and p.username ilike '%' || trim(p_q) || '%'
    order by p.username limit 12) x $$;

-- ===== الحماية: لا هجوم ولا تجسس بين أعضاء التحالف، ولا هجوم بجنود الدعم =====
create or replace function fa_battles_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- معارك الحملات تُكتب عند حسمها، فلا تُمنع هنا
  if exists (select 1 from campaigns where leader_id = new.attacker_id and resolved_at = now()) then return new; end if;
  if fa_same(new.attacker_id, new.defender_id) then raise exception 'لا تهاجم عضواً في تحالفك'; end if;
  if fa_hosting(new.attacker_id) then raise exception 'عندك جنود دعم للدفاع فقط، فلا تهاجم حتى يعودوا'; end if;
  return new;
end $$;
drop trigger if exists battles_fa on battles;
create trigger battles_fa before insert on battles for each row execute function fa_battles_guard();

create or replace function fa_battles_after() returns trigger language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from fa_support where to_id = new.defender_id and status = 'active' order by id loop
    perform fa_support_return(r.id, 'بعد المعركة');
  end loop;
  return new;
end $$;
drop trigger if exists battles_fa_after on battles;
create trigger battles_fa_after after insert on battles for each row execute function fa_battles_after();

create or replace function fa_campaigns_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare h uuid;
begin
  select holder_id into h from castles where id = new.castle_id;
  if fa_same(new.leader_id, h) then raise exception 'يحمي هذه القلعة عضو في تحالفك الحر'; end if;
  if fa_hosting(new.leader_id) then raise exception 'عندك جنود دعم للدفاع فقط، فلا تقود حملة حتى يعودوا'; end if;
  return new;
end $$;
drop trigger if exists campaigns_fa on campaigns;
create trigger campaigns_fa before insert on campaigns for each row execute function fa_campaigns_guard();

-- إشعار تحالف المدافع بالحملة ليرسل الدعم
create or replace function fa_campaigns_notify() returns trigger language plpgsql security definer set search_path = public as $$
declare h profiles; c castles; al bigint;
begin
  select * into c from castles where id = new.castle_id;
  if c.holder_id is null then return new; end if;
  al := fa_of(c.holder_id);
  if al is null or al is not distinct from new.fa_id then return new; end if;
  select * into h from profiles where id = c.holder_id;
  perform fa_sys(al, 'تُحشد حملة على ' || c.name_ar || ' التي يحميها ' || h.username || '، وتزحف بعد '
    || coalesce(wait_txt(new.strikes_at), 'قليل') || '. أرسلوا إليه جنود الدعم قبل الزحف.');
  perform fa_letter_all(al, 'تُحشد حملة على ' || c.name_ar || ' التي يحميها ' || h.username || ' من تحالفك «' || fa_name_of(al) || '». أرسل إليه جنود الدعم من صفحة التحالف الحر قبل الزحف.', h.id);
  return new;
end $$;
drop trigger if exists campaigns_fa_notify on campaigns;
create trigger campaigns_fa_notify after insert on campaigns for each row execute function fa_campaigns_notify();

create or replace function fa_campaign_members_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare h uuid;
begin
  if new.status <> 'joined' or (tg_op = 'UPDATE' and old.status = 'joined') then return new; end if;
  select c.holder_id into h from campaigns cp join castles c on c.id = cp.castle_id where cp.id = new.campaign_id;
  if fa_same(new.user_id, h) then raise exception 'يحمي هذه القلعة عضو في تحالفك الحر'; end if;
  if fa_hosting(new.user_id) then raise exception 'عندك جنود دعم للدفاع فقط، فلا تنضم إلى حملة حتى يعودوا'; end if;
  return new;
end $$;
drop trigger if exists campaign_members_fa on campaign_members;
create trigger campaign_members_fa before insert or update on campaign_members for each row execute function fa_campaign_members_guard();

create or replace function fa_spy_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if fa_same(new.spy_id, new.holder_id) then raise exception 'لا تتجسس على عضو في تحالفك'; end if;
  return new;
end $$;
drop trigger if exists spy_missions_fa on spy_missions;
create trigger spy_missions_fa before insert on spy_missions for each row execute function fa_spy_guard();

create or replace function fa_castle_guard(p_castle integer) returns void language plpgsql stable security definer set search_path = public as $$
declare h uuid;
begin
  select holder_id into h from castles where id = p_castle;
  if fa_same(auth.uid(), h) then raise exception 'يحمي هذه القلعة عضو في تحالفك الحر'; end if;
  if fa_hosting(auth.uid()) then raise exception 'عندك جنود دعم للدفاع فقط، فلا تهاجم حتى يعودوا'; end if;
end $$;

-- لا يُرسل الجنود العائلي ولا تُباع وحدات وهي دعم
do $$
declare r record; src text; n text;
begin
  for r in select p.oid, p.proname from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname = 'public' and p.prokind = 'f' and p.proname in ('attack_castle') loop
    src := pg_get_functiondef(r.oid);
    if position('fa_castle_guard' in src) > 0 then continue; end if;
    n := regexp_replace(src, E'\\nbegin\\s*\\n', E'\nbegin\n  perform fa_castle_guard($1);\n');
    if n <> src then execute n; end if;
  end loop;
end $$;

-- ===== مضاعفة خسائر المهاجم إذا خسر =====
do $$
declare d text; n text; cnt int := 0;
begin
  d := pg_get_functiondef('public.attack_player(uuid)'::regprocedure);
  if position('attack_loss_mult' in d) = 0 then
    n := regexp_replace(d, 'al\s*:=\s*apply_losses\(\s*me\.id\s*,\s*0\.15\s*\+\s*0\.15\s*\*\s*ratio\s*\)', 'al := apply_losses(me.id, (0.15 + 0.15 * ratio) * gs(''attack_loss_mult''))', 'g');
    if n <> d then execute n; cnt := cnt + 1; else raise notice 'لم تُعدَّل خسائر attack_player'; end if;
  else cnt := cnt + 1; end if;
  begin
    d := pg_get_functiondef('public.attack_castle_core(integer)'::regprocedure);
    if position('attack_loss_mult' in d) = 0 then
      n := regexp_replace(d, 'al\s*:=\s*apply_losses\(\s*me\.id\s*,\s*0\.15\s*\+\s*0\.15\s*\*\s*ratio\s*\)', 'al := apply_losses(me.id, (0.15 + 0.15 * ratio) * gs(''attack_loss_mult''))', 'g');
      if n <> d then execute n; cnt := cnt + 1; else raise notice 'لم تُعدَّل خسائر attack_castle_core'; end if;
    else cnt := cnt + 1; end if;
  exception when undefined_function then raise notice 'لا توجد attack_castle_core'; end;
  d := pg_get_functiondef('public.resolve_campaigns()'::regprocedure);
  if position('attack_loss_mult' in d) = 0 then
    n := regexp_replace(d, 'case\s+when\s+won\s+then\s+0\.15\s*\*\s*ratio\s+else\s+0\.15\s*\+\s*0\.15\s*\*\s*ratio\s+end', 'case when won then 0.15 * ratio else (0.15 + 0.15 * ratio) * gs(''attack_loss_mult'') end', 'g');
    if n <> d then execute n; cnt := cnt + 1; else raise notice 'لم تُعدَّل خسائر resolve_campaigns'; end if;
  else cnt := cnt + 1; end if;
  raise notice 'مضاعفة الخسائر في % مواضع', cnt;
end $$;

-- ===== التحديث الدوري =====
create or replace function fa_tick() returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  -- جنود الدعم الذين انتهت مدتهم
  for r in select id from fa_support where status = 'active' and ends_at <= now() order by id loop
    perform fa_support_return(r.id, 'انتهت مدة الدعم');
  end loop;
  -- المحظورون يخرجون
  for r in select m.user_id from fa_members m join profiles p on p.id = m.user_id where p.banned loop
    perform fa_remove_member(r.user_id, false, 'حُظر');
  end loop;
  -- الغائبون
  for r in select m.user_id, m.alliance_id, p.username from fa_members m join profiles p on p.id = m.user_id
           where coalesce(p.last_seen, p.created_at) < now() - make_interval(days => gs('fa_inactive_days')::int) loop
    perform fa_sys(r.alliance_id, 'خرج ' || r.username || ' من التحالف تلقائياً لغيابه ' || gs('fa_inactive_days')::int || ' أيام.');
    perform maester_letter(r.user_id, 'أُخرجت من تحالف «' || fa_name_of(r.alliance_id) || '» لغيابك ' || gs('fa_inactive_days')::int || ' أيام. ولك أن تدخل تحالفاً متى عدت.');
    perform fa_remove_member(r.user_id, false, 'الغياب');
    if (select leader_id from free_alliances where id = r.alliance_id) is not null then
      perform maester_letter((select leader_id from free_alliances where id = r.alliance_id), 'أُخرج ' || r.username || ' من تحالفك لغيابه، فلك أن تدعو غيره.');
    end if;
  end loop;
  -- القائد في الحرس الليلي: تنتقل القيادة
  for r in select a.id from free_alliances a where a.dissolved_at is null and a.leader_id is not null and nw_in(a.leader_id)
             and exists (select 1 from fa_members m where m.alliance_id = a.id and m.user_id <> a.leader_id and not nw_in(m.user_id)) loop
    perform fa_pass_lead(r.id, null);
  end loop;
  -- من في الحرس الليلي: يعود دعمه
  for r in select distinct s.id from fa_support s where s.status = 'active' and (nw_in(s.to_id) or nw_in(s.from_id)) loop
    perform fa_support_return(r.id, 'الحرس الليلي');
  end loop;
  -- مهلة إكمال العدد
  for r in select a.id from free_alliances a where a.dissolved_at is null and a.under_since is not null
             and a.under_since < now() - make_interval(hours => gs('fa_grace_h')::int) and fa_count(a.id) < gs('fa_min') loop
    perform fa_dissolve_core(r.id, 'لأنه لم يكمل ' || gs('fa_min')::int || ' أعضاء في المهلة');
  end loop;
end $$;

do $$ declare src text;
begin
  src := pg_get_functiondef('public.system_tick()'::regprocedure);
  if position('fa_tick' in src) = 0 then
    src := regexp_replace(src, 'end\s*\$function\$\s*$', '  begin perform fa_tick(); exception when others then insert into auto_event_errors (step, err) values (''fa_tick'', sqlerrm); end;' || E'\n' || 'end $function$');
    if position('fa_tick' in src) = 0 then raise exception 'لم يُعثر على موضع التحديث التلقائي'; end if;
    execute src;
  end if;
end $$;

-- ===== لوحة المايستر =====
create or replace function admin_fa_list() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'on', gs('fa_on') = 1,
    'list', (select coalesce(json_agg(x order by x.dissolved_at desc nulls first, x.created_at desc), '[]'::json) from (
      select a.id, a.name, a.created_at, a.dissolved_at, a.dissolved_note, a.under_since, a.max_members, fa_cap(a.id) cap, fa_count(a.id) count,
        (select username from profiles where id = a.leader_id) leader,
        (select count(*) from campaigns where fa_id = a.id and status = 'won') wins,
        (select count(*) from campaigns where fa_id = a.id and status = 'lost') losses,
        (select count(*) from fa_messages where alliance_id = a.id and user_id is not null) msgs,
        (select max(created_at) from fa_messages where alliance_id = a.id) last_at,
        (select count(*) from fa_support where alliance_id = a.id and status = 'active') supports,
        (select json_agg(json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code) order by m.joined_at) from fa_members m join profiles p on p.id = m.user_id where m.alliance_id = a.id) members
      from free_alliances a where a.dissolved_at is null or a.dissolved_at > now() - interval '14 days') x));
end $$;

create or replace function admin_fa_detail(p_id bigint) returns json language plpgsql stable security definer set search_path = public as $$
declare a free_alliances;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from free_alliances where id = p_id;
  if not found then raise exception 'التحالف غير موجود'; end if;
  return json_build_object('id', a.id, 'name', a.name, 'leader_id', a.leader_id, 'created_at', a.created_at, 'dissolved_at', a.dissolved_at, 'dissolved_note', a.dissolved_note,
    'max_members', a.max_members, 'cap', fa_cap(a.id), 'default_max', gs('fa_max'), 'under_since', a.under_since,
    'founder', (select username from profiles where id = a.founder_id),
    'members', (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code, 'family', (select name_ar from families where code = p.family_code),
        'leader', p.id = a.leader_id, 'joined_at', m.joined_at, 'seen', p.last_seen, 'power', fa_power(p.id)) order by (p.id = a.leader_id) desc, m.joined_at), '[]'::json)
      from fa_members m join profiles p on p.id = m.user_id where m.alliance_id = a.id),
    'invites', (select coalesce(json_agg(json_build_object('name', p.username, 'kind', i.kind, 'status', i.status, 'at', i.created_at) order by i.id desc), '[]'::json)
      from (select * from fa_invites where alliance_id = a.id order by id desc limit 40) i join profiles p on p.id = i.user_id),
    'aid', (select coalesce(json_agg(json_build_object('kind', x.kind, 'from', (select username from profiles where id = x.from_id), 'to', (select username from profiles where id = x.to_id),
        'text', case when x.kind = 'res' then concat_ws('، ', nullif((x.payload->>'wood')::int, 0) || ' خشب', nullif((x.payload->>'iron')::int, 0) || ' حديد', nullif((x.payload->>'grain')::int, 0) || ' حبوب', nullif((x.payload->>'horses')::int, 0) || ' خيل') else fa_units_text(x.payload) end,
        'power', x.power, 'at', x.created_at) order by x.id desc), '[]'::json)
      from (select * from fa_aid where alliance_id = a.id order by id desc limit 100) x),
    'supports', (select coalesce(json_agg(json_build_object('id', s.id, 'from', (select username from profiles where id = s.from_id), 'to', (select username from profiles where id = s.to_id),
        'units', fa_units_text(s.units), 'status', s.status, 'ends_at', s.ends_at, 'returned', case when s.returned is not null then fa_units_text(s.returned) end, 'reason', s.reason, 'at', s.created_at) order by s.id desc), '[]'::json)
      from (select * from fa_support where alliance_id = a.id order by id desc limit 40) s),
    'camps', (select coalesce(json_agg(json_build_object('castle', c.name_ar, 'status', cp.status, 'at', cp.created_at, 'leader', (select username from profiles where id = cp.leader_id)) order by cp.id desc), '[]'::json)
      from campaigns cp join castles c on c.id = cp.castle_id where cp.fa_id = a.id),
    'chat', (select coalesce(json_agg(json_build_object('id', m.id, 'name', p.username, 'family_code', p.family_code, 'body', m.body, 'at', m.created_at) order by m.id), '[]'::json)
      from (select * from fa_messages where alliance_id = a.id order by id desc limit 300) m left join profiles p on p.id = m.user_id));
end $$;

create or replace function admin_fa_action(p_id bigint, p_action text, p_user uuid default null, p_text text default null, p_num int default null) returns void
language plpgsql security definer set search_path = public as $$
declare a free_alliances; n text; u profiles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from free_alliances where id = p_id and dissolved_at is null for update;
  if not found then raise exception 'التحالف غير موجود أو محلول'; end if;
  if p_action = 'dissolve' then
    perform fa_dissolve_core(a.id, coalesce(nullif(trim(p_text), ''), 'بقرار المايستر الأكبر'));
  elsif p_action = 'rename' then
    n := fa_name_ok(p_text, a.id);
    update free_alliances set name = n where id = a.id;
    perform fa_sys(a.id, 'غيّر المايستر الأكبر اسم التحالف إلى «' || n || '».');
  elsif p_action = 'max' then
    if p_num is not null and (p_num < gs('fa_min') or p_num > 50) then raise exception 'العدد من % إلى 50', gs('fa_min')::int; end if;
    if p_num is not null and p_num < fa_count(a.id) then raise exception 'في التحالف الآن % أعضاء', fa_count(a.id); end if;
    update free_alliances set max_members = p_num where id = a.id;
    perform fa_sys(a.id, 'صار حد أعضاء التحالف ' || coalesce(p_num, gs('fa_max')::int) || ' بقرار المايستر الأكبر.');
    if a.leader_id is not null then perform maester_letter(a.leader_id, 'صار حد أعضاء تحالف «' || a.name || '» ' || coalesce(p_num, gs('fa_max')::int) || ' أعضاء.'); end if;
  elsif p_action = 'kick' then
    if fa_of(p_user) is distinct from a.id then raise exception 'ليس عضواً في هذا التحالف'; end if;
    select * into u from profiles where id = p_user;
    perform fa_sys(a.id, 'أخرج المايستر الأكبر ' || u.username || ' من التحالف.');
    perform maester_letter(u.id, 'أُخرجت من تحالف «' || a.name || '» بقرار المايستر الأكبر.');
    perform fa_remove_member(u.id, false, 'بقرار المايستر');
  elsif p_action = 'leader' then
    if fa_of(p_user) is distinct from a.id then raise exception 'ليس عضواً في هذا التحالف'; end if;
    perform fa_pass_lead(a.id, p_user);
  else raise exception 'أمر غير معروف'; end if;
end $$;

revoke execute on function fa_sys(bigint, text), fa_letter_all(bigint, text, uuid), fa_support_return(bigint, text), fa_support_return_user(uuid, text),
  fa_after_change(bigint), fa_pass_lead(bigint, uuid), fa_remove_member(uuid, boolean, text), fa_dissolve_core(bigint, text), fa_tick() from public, anon, authenticated;
grant execute on function fa_found(text), fa_rename(text), fa_invite(uuid), fa_request(bigint), fa_answer(bigint, boolean), fa_cancel(bigint), fa_leave(), fa_kick(uuid),
  fa_transfer(uuid), fa_dissolve(), fa_say(text), fa_feed(bigint), fa_unread(), fa_send_res(uuid, int, int, int, int), fa_send_troops(uuid, jsonb),
  fa_support_send(uuid, jsonb), fa_support_recall(bigint), fa_targets(), fa_campaign(integer), fa_state(), fa_rank(), fa_find(text),
  admin_fa_list(), admin_fa_detail(bigint), admin_fa_action(bigint, text, uuid, text, int) to authenticated;

select 'تم' as "التحالفات الحرة",
  case when position('attack_loss_mult' in pg_get_functiondef('public.attack_player(uuid)'::regprocedure)) > 0 then 'تم' else 'لا' end as "مضاعفة خسائر الهجوم",
  case when position('attack_loss_mult' in pg_get_functiondef('public.resolve_campaigns()'::regprocedure)) > 0 then 'تم' else 'لا' end as "مضاعفة خسائر الحملات",
  case when position('fa_tick' in pg_get_functiondef('public.system_tick()'::regprocedure)) > 0 then 'تم' else 'لا' end as "التحديث الدوري";
