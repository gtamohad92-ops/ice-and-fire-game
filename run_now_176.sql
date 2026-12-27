-- المايستر يعيّن سيد المملكة ويعزله، والمعزول ممنوع من سيادة المملكة مدة يحددها
create table if not exists region_lord_override (region text primary key, user_id uuid references profiles(id) on delete cascade, set_at timestamptz default now());
create table if not exists region_lord_bans (user_id uuid primary key references profiles(id) on delete cascade, region text, until timestamptz not null, set_at timestamptz default now());
alter table region_lord_override enable row level security;
alter table region_lord_bans enable row level security;

do $$
declare d text := pg_get_functiondef('public.refresh_region_lords()'::regprocedure); n text;
begin
  if position('region_lord_override' in d) > 0 then return; end if;
  n := regexp_replace(d, '(insert into region_lords \(region, id, influence\))',
    'insert into region_lords (region, id, influence)
    select o.region, o.user_id, p.influence from region_lord_override o join profiles p on p.id = o.user_id join families f on f.code = p.family_code
    where f.region = o.region and not p.banned and not p.is_admin and p.id is distinct from king_id();
  \1');
  n := regexp_replace(n, 'where x\.pw > 0', 'where x.pw > 0 and not exists (select 1 from region_lords rl where rl.region = x.region) and not exists (select 1 from region_lord_bans b where b.user_id = x.id and b.until > now())');
  if position('region_lord_bans' in n) = 0 or position('region_lord_override' in n) = 0 then raise exception 'لم يُعثر على موضع التعديل في refresh_region_lords'; end if;
  execute n;
end $$;

create or replace function admin_realms() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select json_agg(json_build_object(
      'region', rt.region, 'title_m', rt.title_m,
      'lord', (select json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code) from region_lords l join profiles p on p.id = l.id where l.region = rt.region),
      'appointed', exists (select 1 from region_lord_override o where o.region = rt.region),
      'bans', (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'until', b.until)), '[]'::json) from region_lord_bans b join profiles p on p.id = b.user_id where b.region = rt.region and b.until > now()),
      'players', (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code, 'family', f.name_ar, 'power', (ap.atk + ap.def)) order by (ap.atk + ap.def) desc), '[]'::json)
                  from profiles p join families f on f.code = p.family_code cross join lateral army_power(p.id) ap where f.region = rt.region and not p.is_admin and not p.banned and p.id is distinct from king_id())
    ) order by rt.region) from region_titles rt);
end $$;

create or replace function admin_set_region_lord(p_region text, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if not exists (select 1 from profiles p join families f on f.code = p.family_code where p.id = p_user and f.region = p_region and not p.banned) then raise exception 'اللاعب ليس من عائلات هذه المملكة'; end if;
  if p_user = king_id() then raise exception 'الملك لا يكون سيد مملكة'; end if;
  delete from region_lord_bans where user_id = p_user;
  insert into region_lord_override (region, user_id) values (p_region, p_user) on conflict (region) do update set user_id = excluded.user_id, set_at = now();
  perform refresh_region_lords();
end $$;

create or replace function admin_depose_region_lord(p_region text, p_days int) returns void
language plpgsql security definer set search_path = public as $$
declare cur uuid; g text; u timestamptz;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select id into cur from region_lords where region = p_region;
  if cur is null then raise exception 'لا سيد لهذه المملكة الآن'; end if;
  select gender into g from profiles where id = cur;
  u := case when coalesce(p_days, 0) >= 3650 then 'infinity'::timestamptz else now() + make_interval(days => greatest(coalesce(p_days, 1), 1)) end;
  delete from region_lord_override where region = p_region;
  insert into region_lord_bans (user_id, region, until) values (cur, p_region, u) on conflict (user_id) do update set region = excluded.region, until = excluded.until, set_at = now();
  perform maester_letter(cur, 'بأمر المايستر الأكبر عُزل' || case when g = 'f' then 'تِ' else 'تَ' end || ' عن سيادة ' || p_region ||
    '، ولا ت' || case when g = 'f' then 'عودين' else 'عود' end || ' إليها ' || case when u = 'infinity'::timestamptz then 'حتى إشعار آخر' else 'قبل ' || ar_when(u) end || '، ولو صار جيش' || case when g = 'f' then 'كِ' else 'ك' end || ' الأقوى في المملكة.');
  perform refresh_region_lords();
end $$;

create or replace function admin_unban_region_lord(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  delete from region_lord_bans where user_id = p_user;
  perform refresh_region_lords();
end $$;

create or replace function admin_clear_region_override(p_region text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  delete from region_lord_override where region = p_region;
  perform refresh_region_lords();
end $$;
grant execute on function admin_realms(), admin_set_region_lord(text, uuid), admin_depose_region_lord(text, int), admin_unban_region_lord(uuid), admin_clear_region_override(text) to authenticated;
select 'تم' as "إدارة سيادة الممالك";
