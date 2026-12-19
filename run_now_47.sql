-- ===== قلاع أكثر حسب حجم العائلة + السيد يهاجم ويغيب عن قلعته =====
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('castle_per_members', 5, 'أفراد العائلة لكل قلعة', 'war', 13, 1, 100),
 ('castle_min', 2, 'أقل حد لقلاع العائلة', 'war', 14, 1, 20),
 ('castle_max', 5, 'أعلى حد لقلاع العائلة', 'war', 15, 1, 50),
 ('lord_away_hours', 12, 'غياب السيد عن قلعته بعد الهجوم (ساعات)', 'war', 16, 0, 168)
on conflict (key) do nothing;

alter table profiles add column if not exists lord_away_until timestamptz;

create or replace function family_castle_cap(p_family text) returns int
language sql stable security definer set search_path = public as $$
  select least(gs('castle_max'), greatest(gs('castle_min'),
    floor((select count(*) from profiles where family_code = p_family and not is_admin and not banned) / gs('castle_per_members'))))::int $$;

create or replace function lord_is_away(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select lord_away_until > now() from profiles where id = p_id), false) $$;

create or replace function castle_defense(p_castle integer) returns bigint
language sql stable security definer set search_path = public as $$
  select case when c.holder_id is null or lord_is_away(c.holder_id) then castle_garrison()
              else (round((army_power(c.holder_id)).def * 1.25 / 10.0) * 10)::bigint end
  from castles c where c.id = p_castle $$;

create or replace function castle_rules() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('cost', gs('attack_cost'), 'per', gs('castle_per_members'), 'min', gs('castle_min'), 'max', gs('castle_max'), 'hours', gs('lord_away_hours'),
    'cap', family_castle_cap(p.family_code), 'members', (select count(*) from profiles x where x.family_code = p.family_code and not x.is_admin and not x.banned),
    'owned', (select count(*) from castles c where c.owner_family = p.family_code), 'away_until', p.lord_away_until)
  from profiles p where p.id = auth.uid() $$;

drop function if exists castles_list();
create or replace function castles_list() returns table(id integer, name_ar text, region text, owner_family text, owner_name text, home_name text, holder_id uuid, holder_name text, defense bigint, mine boolean, spied_until timestamptz, level integer, away_until timestamptz)
language sql stable security definer set search_path = public as $$
  with fam as (select family_code from profiles where id = auth.uid()),
  spied as (select castle_id, max(created_at) + interval '1 day' as until from spy_missions
            where spy_id = auth.uid() and success and created_at > now() - interval '1 day' group by castle_id)
  select c.id, c.name_ar, c.region, c.owner_family, fo.name_ar, fh.name_ar, c.holder_id, p.username,
         case when is_admin() or c.owner_family = (select family_code from fam) or s.until is not null then castle_defense(c.id) end,
         c.owner_family = (select family_code from fam), s.until, castle_level(castle_defense(c.id)),
         case when p.lord_away_until > now() then p.lord_away_until end
  from castles c
  left join families fo on fo.code = c.owner_family
  left join families fh on fh.code = c.home_family
  left join profiles p on p.id = c.holder_id
  left join spied s on s.castle_id = c.id
  order by c.sort $$;
grant execute on function castles_list(), castle_rules() to authenticated;
grant execute on function castles_list() to anon;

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
    defender_label := 'حرس ' || coalesce(owner_name, c.name_ar) || case when c.holder_id is not null then ' (سيدها غائب)' else '' end;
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
      perform add_influence(h.id, -gs('inf_castle_lost')::bigint);
    end if;
    update castles set holder_id = null where holder_id = me.id and id <> c.id;  -- ينتقل السيد إلى قلعته الجديدة
    update castles set owner_family = me.family_code, holder_id = me.id, captured_at = now() where id = c.id;
    perform add_influence(me.id, gs('inf_castle_take')::bigint);
    insert into news (body, kind) values (me.username || case when me.gender = 'f' then ' استولت على ' else ' استولى على ' end
      || c.name_ar || ' من ' || coalesce(owner_name, 'حاميتها'), 'castle');
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    perform add_influence(me.id, -gs('inf_castle_fail')::bigint);
    if h.id is not null then
      dl := apply_losses(h.id, 0.15 * ratio);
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

select 'تم' as "قلاع العائلة وغياب السيد";
