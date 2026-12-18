-- ===== تتويج يومي لألقاب البلاط + حد أدنى للعرش =====
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('king_min', 300, 'أقل نفوذ لاعتلاء العرش', 'war', 12, 0, 1000000)
on conflict (key) do nothing;

create table if not exists court_snapshot (id uuid primary key references profiles(id) on delete cascade, rk int not null, influence bigint not null);
create table if not exists court_meta (k int primary key default 1, crowned_on date, crowned_at timestamptz, king uuid);
insert into court_meta (k) values (1) on conflict do nothing;
alter table court_snapshot enable row level security;
alter table court_meta enable row level security;
revoke all on court_snapshot, court_meta from anon, authenticated;

create or replace function crown_court(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare old_king uuid; new_king uuid; kname text; kg text; top_inf bigint; shift int := 0;
begin
  perform pg_advisory_xact_lock(hashtext('crown_court'));
  if not p_force and exists (select 1 from court_meta where crowned_on >= muscat_today()) then return; end if;
  select king into old_king from court_meta where k = 1;
  select max(influence) into top_inf from profiles where not is_admin and not banned;
  if coalesce(top_inf, 0) < gs('king_min') then shift := 1; end if;
  delete from court_snapshot;
  insert into court_snapshot (id, rk, influence)
    select id, rk + shift, influence from (
      select id, influence, (row_number() over (order by influence desc, created_at))::int rk
      from profiles where not is_admin and not banned and influence > 0) x
    where rk + shift <= 12;
  select id into new_king from court_snapshot where rk = 1;
  update court_meta set crowned_on = muscat_today(), crowned_at = now(), king = new_king where k = 1;
  if new_king is distinct from old_king then
    if new_king is not null then
      select username, gender into kname, kg from profiles where id = new_king;
      insert into news (body, kind) values ('تُوِّج' || case when kg = 'f' then 'ت ' else ' ' end || kname || case when kg = 'f' then ' ملكةً' else ' ملكاً' end || ' على الممالك السبع', 'maester');
    elsif old_king is not null then
      insert into news (body, kind) values ('العرش الحديدي شاغر، ولم يبلغ أحد بعدُ ما يؤهله للتاج', 'maester');
    end if;
  end if;
end $$;
revoke all on function crown_court(boolean) from public, anon, authenticated;

create or replace function admin_crown_now() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  perform crown_court(true);
  insert into activity_log (user_id, user_name, kind, body) values (auth.uid(), 'المايستر الأكبر', 'admin', 'أعاد توزيع ألقاب البلاط الآن');
end $$;

create or replace function court_info() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('crowned_at', m.crowned_at, 'king', m.king, 'king_min', gs('king_min'),
    'top_influence', case when is_admin() then (select max(influence) from profiles where not is_admin and not banned) end)
  from court_meta m where k = 1 $$;
grant execute on function admin_crown_now(), court_info() to authenticated;

CREATE OR REPLACE FUNCTION public.player_honors()
 RETURNS TABLE(id uuid, court text, lord text, lord_region text, protector boolean, castle_title text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with players as (
    select p.id, p.gender, p.influence, p.created_at, p.family_code, f.region,
           (army_power(p.id)).atk + (army_power(p.id)).def as power
    from profiles p left join families f on f.code = p.family_code where not p.is_admin
  ), court as (
    select id, influence, rk from court_snapshot
  ), lords as (
    select distinct on (region) id, region from players where power > 0 order by region, power desc, created_at
  ), top_family as (
    select code from family_ranking() where rank = 1 and castles > 0
  )
  select p.id,
         (select (select case when p.gender = 'f' then t.title_f else t.title_m end from titles t where t.rank = c.rk) from court c where c.id = p.id),
         (select case when p.gender = 'f' then rt.title_f else rt.title_m end
            from lords l join region_titles rt on rt.region = l.region where l.id = p.id),
         (select l.region from lords l where l.id = p.id),
         p.family_code in (select code from top_family),
         (select case when p.gender = 'f' then 'سيدة ' else 'سيد ' end || c.name_ar from castles c where c.holder_id = p.id)
  from players p
$function$;

CREATE OR REPLACE FUNCTION public.auto_events()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s record; m record; w record; rg text;
begin
  if auth.uid() is null then return; end if;
  perform crown_court(false);
  perform resolve_watch_call();
  perform resolve_threats();
  perform resolve_decrees();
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
end $function$;


-- بطاقة اللاعب: النفوذ يظهر للمايستر فقط
create or replace function public_profile(p_id uuid) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'id', p.id, 'name', p.username, 'gender', p.gender, 'family_code', p.family_code,
    'family', f.name_ar, 'region', f.region,
    'castle', (select c.name_ar from castles c where c.holder_id = p.id limit 1),
    'family_castles', coalesce((select json_agg(json_build_object('name', c.name_ar, 'home', c.home_family = p.family_code,
                         'holder', (select h.username from profiles h where h.id = c.holder_id)) order by c.sort, c.name_ar)
                       from castles c where c.owner_family = p.family_code), '[]'::json),
    'articles', (select count(*) from articles a where a.author_id = p.id and a.status = 'approved'),
    'influence', case when is_admin() then p.influence end)
  from profiles p left join families f on f.code = p.family_code
  where p.id = p_id and not p.is_admin
$$;
grant execute on function public_profile(uuid) to anon, authenticated;

select crown_court(true);
select 'تم' as "التتويج اليومي";
