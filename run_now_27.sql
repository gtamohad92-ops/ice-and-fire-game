-- شغّل هذا الملف كاملاً مرة واحدة (تهديدات المناطق ومستويات القلاع)
-- الخطوة 33: لكل منطقة تهديد يقع على قلاعها المملوكة كل أسبوعين تقريباً، بإنذار قبل 24 ساعة

-- ===== مستويات القلاع =====
create or replace function castle_level(p_def bigint) returns int
language sql immutable as $$
  select case when p_def < 500 then 1 when p_def < 2000 then 2 when p_def < 8000 then 3 when p_def < 30000 then 4 else 5 end
$$;

drop function if exists castles_list();
create function castles_list() returns table(
  id int, name_ar text, region text, owner_family text, owner_name text, home_name text,
  holder_id uuid, holder_name text, defense bigint, mine boolean, spied_until timestamptz, level int)
language sql security definer stable set search_path = public as $$
  with fam as (select family_code from profiles where id = auth.uid()),
  spied as (select castle_id, max(created_at) + interval '1 day' as until from spy_missions
            where spy_id = auth.uid() and success and created_at > now() - interval '1 day' group by castle_id)
  select c.id, c.name_ar, c.region, c.owner_family, fo.name_ar, fh.name_ar, c.holder_id, p.username,
         case when is_admin() or c.owner_family = (select family_code from fam) or s.until is not null
              then castle_defense(c.id) end,
         c.owner_family = (select family_code from fam),
         s.until,
         castle_level(castle_defense(c.id))
  from castles c
  left join families fo on fo.code = c.owner_family
  left join families fh on fh.code = c.home_family
  left join profiles p on p.id = c.holder_id
  left join spied s on s.castle_id = c.id
  order by c.sort
$$;
grant execute on function castles_list() to anon, authenticated;

-- ===== الجداول =====
create table if not exists threat_schedule (
  region text primary key,
  next_at timestamptz not null
);
create table if not exists threats (
  id bigserial primary key,
  region text not null,
  warned_at timestamptz not null default now(),
  strikes_at timestamptz not null,
  status text not null default 'warned' check (status in ('warned','done')),
  resolved_at timestamptz
);
create table if not exists threat_letters (
  id bigserial primary key,
  threat_id bigint references threats(id) on delete cascade,
  user_id uuid references profiles(id) on delete cascade,
  castle_name text, region text,
  kind text not null check (kind in ('warn','result')),
  strength int, defense bigint, repelled boolean, loss jsonb,
  created_at timestamptz not null default now(),
  seen boolean not null default false
);
create index if not exists threat_letters_user on threat_letters(user_id, created_at desc);
alter table threat_schedule enable row level security;
alter table threats enable row level security;
alter table threat_letters enable row level security;
revoke all on threat_schedule, threats, threat_letters from anon, authenticated;

-- أول موعد لكل منطقة: يوم عشوائي خلال الأسبوعين القادمين
insert into threat_schedule (region, next_at)
  select distinct region, now() + random() * interval '14 days' from castles
on conflict (region) do nothing;

-- ===== بدء التهديد: إنذار لسادة القلاع المملوكة في المنطقة =====
create or replace function start_threat(p_region text) returns int
language plpgsql security definer set search_path = public as $$
declare t bigint; n int;
begin
  update threat_schedule set next_at = now() + interval '11 days' + random() * interval '6 days' where region = p_region;
  if exists (select 1 from threats where region = p_region and status = 'warned') then return -1; end if;
  if not exists (select 1 from castles c join profiles p on p.id = c.holder_id where c.region = p_region and not p.is_admin) then return 0; end if;
  insert into threats (region, strikes_at) values (p_region, now() + interval '24 hours') returning id into t;
  insert into threat_letters (threat_id, user_id, castle_name, region, kind)
    select t, c.holder_id, c.name_ar, c.region, 'warn'
    from castles c join profiles p on p.id = c.holder_id where c.region = p_region and not p.is_admin;
  get diagnostics n = row_count;
  return n;
end $$;
revoke execute on function start_threat(text) from public, anon, authenticated;

-- ===== وقوع التهديد بعد 24 ساعة =====
create or replace function resolve_threats() returns void
language plpgsql security definer set search_path = public as $$
declare t threats; c record; s int; d bigint; pct int; r player_resources; l jsonb;
begin
  for t in select * from threats where status = 'warned' and strikes_at <= now() order by id for update skip locked loop
    for c in select cs.id, cs.name_ar, cs.holder_id from castles cs join profiles p on p.id = cs.holder_id
             where cs.region = t.region and not p.is_admin loop
      s := 600 + floor(random() * 401)::int;
      d := castle_defense(c.id);
      if d >= s then
        update profiles set influence = influence + 10 where id = c.holder_id;
        insert into threat_letters (threat_id, user_id, castle_name, region, kind, strength, defense, repelled)
          values (t.id, c.holder_id, c.name_ar, t.region, 'result', s, d, true);
      else
        pct := least(10, greatest(3, round(3 + 7 * (s - d)::numeric / s)))::int;
        select * into r from player_resources where user_id = c.holder_id for update;
        l := json_build_object('pct', pct,
          'wood', floor(coalesce(r.wood, 0) * pct / 100.0), 'iron', floor(coalesce(r.iron, 0) * pct / 100.0),
          'grain', floor(coalesce(r.grain, 0) * pct / 100.0), 'horses', floor(coalesce(r.horses, 0) * pct / 100.0))::jsonb;
        if r.user_id is not null then
          update player_resources set wood = wood - (l->>'wood')::int, iron = iron - (l->>'iron')::int,
            grain = grain - (l->>'grain')::int, horses = horses - (l->>'horses')::int where user_id = c.holder_id;
        end if;
        insert into threat_letters (threat_id, user_id, castle_name, region, kind, strength, defense, repelled, loss)
          values (t.id, c.holder_id, c.name_ar, t.region, 'result', s, d, false, l);
      end if;
    end loop;
    update threats set status = 'done', resolved_at = now() where id = t.id;
  end loop;
end $$;
revoke execute on function resolve_threats() from public, anon, authenticated;

-- ===== التلقائي: يُضاف إلى ما يجري عند فتح اللعبة =====
create or replace function auto_events() returns void
language plpgsql security definer set search_path = public as $$
declare s record; m record; w record; rg text;
begin
  if auth.uid() is null then return; end if;
  perform resolve_watch_call();
  perform resolve_threats();
  select * into s from next_sale_slot();
  if s.slot is not null and now() >= s.starts and not winter_active() then
    perform do_launch_sale(s.slot, s.pct, s.days, s.ends, null);
  end if;
  select * into m from next_merchant_week();
  if now() >= m.starts then perform do_launch_merchant(m.week, m.ends); end if;
  select * into w from next_watch_cycle();
  if now() >= w.starts then perform do_launch_watch(w.month, w.ends); end if;
  for rg in select region from threat_schedule where next_at <= now() for update skip locked loop
    perform start_threat(rg);
  end loop;
end $$;
grant execute on function auto_events() to authenticated;

-- ===== رسائل التهديد للاعب =====
create or replace function my_threat_letters() returns setof threat_letters
language sql security definer stable set search_path = public as $$
  select * from threat_letters where user_id = auth.uid() order by created_at desc, id desc limit 50
$$;
grant execute on function my_threat_letters() to authenticated;

create or replace function mark_threat_letters_read() returns void
language sql security definer set search_path = public as $$
  update threat_letters set seen = true where user_id = auth.uid() and not seen
$$;
grant execute on function mark_threat_letters_read() to authenticated;

-- ===== لوحة المايستر =====
create or replace function threats_admin() returns table(region text, next_at timestamptz, strikes_at timestamptz, held int)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    select ts.region, ts.next_at,
      (select t.strikes_at from threats t where t.region = ts.region and t.status = 'warned' limit 1),
      (select count(*)::int from castles c join profiles p on p.id = c.holder_id where c.region = ts.region and not p.is_admin)
    from threat_schedule ts order by ts.next_at;
end $$;
grant execute on function threats_admin() to authenticated;

create or replace function launch_threat(p_region text) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  n := start_threat(p_region);
  if n = -1 then raise exception 'يوجد تهديد قائم في هذه المنطقة'; end if;
  if n = 0 then raise exception 'لا توجد قلاع مملوكة في هذه المنطقة'; end if;
  return n;
end $$;
grant execute on function launch_threat(text) to authenticated;

select 'تم تجهيز التهديدات ومستويات القلاع' as "النتيجة";
