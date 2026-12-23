-- ===== الخاملون، آخر ظهور، وتعيين سادة العائلات وعزلهم =====
create table if not exists family_head_override (family_code text primary key, user_id uuid references profiles(id) on delete cascade, set_at timestamptz not null default now());
create table if not exists family_head_bans (user_id uuid primary key references profiles(id) on delete cascade, family_code text, set_at timestamptz not null default now());
alter table family_head_override enable row level security;
alter table family_head_bans enable row level security;

drop function if exists admin_players();
create or replace function admin_players() returns table (id uuid, username text, gender text, family text, region text, login_code text, articles integer, influence bigint, treasury_stars bigint, created_at timestamptz, banned boolean, last_seen timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select p.id, p.username, p.gender, f.name_ar, f.region, p.login_code,
    (select count(*)::int from articles a where a.author_id = p.id and a.status = 'approved'), p.influence, p.treasury_stars, p.created_at, p.banned, p.last_seen
  from profiles p left join families f on f.code = p.family_code where not p.is_admin order by p.created_at desc;
end $$;

create or replace function admin_inactive(p_days int) returns table (id uuid, username text, family_code text, family text, last_seen timestamptz, created_at timestamptz, articles int, banned boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select p.id, p.username, p.family_code, f.name_ar, p.last_seen, p.created_at,
    (select count(*)::int from articles a where a.author_id = p.id and a.status = 'approved'), p.banned
  from profiles p left join families f on f.code = p.family_code
  where not p.is_admin and coalesce(p.last_seen, p.created_at) < now() - make_interval(days => greatest(1, p_days))
  order by coalesce(p.last_seen, p.created_at);
end $$;

create or replace function admin_delete_players(p_ids uuid[]) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update castles set holder_id = null where holder_id = any(p_ids);
  delete from auth.users where id = any(p_ids) and id not in (select id from profiles where is_admin);
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function admin_set_family_head(p_family text, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare old uuid; u profiles; fam text; seat text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select name_ar into fam from families where code = p_family;
  if fam is null then raise exception 'العائلة غير موجودة'; end if;
  select id into old from family_heads where family_code = p_family;
  select * into u from profiles where id = p_user;
  if not found or u.family_code is distinct from p_family or u.is_admin or u.banned then raise exception 'اختر سيداً من أبناء العائلة'; end if;
  delete from family_head_bans where user_id = u.id;
  insert into family_head_override (family_code, user_id) values (p_family, u.id) on conflict (family_code) do update set user_id = excluded.user_id, set_at = now();
  delete from family_heads where family_code = p_family;
  insert into family_heads (family_code, id) values (p_family, u.id);
  select name_ar into seat from castles where home_family = p_family and owner_family = p_family order by sort limit 1;
  if old is distinct from u.id then
    perform maester_letter(u.id, '§lord:' || jsonb_build_object('gain', true, 'k', 'head', 'family', p_family,
      'title', (case when u.gender = 'f' then 'سيدة ' else 'سيد ' end) || coalesce(seat, fam),
      'text', 'عيّن' || case when u.gender = 'f' then 'كِ' else 'ك' end || ' المايستر الأكبر ' || case when u.gender = 'f' then 'سيدةً' else 'سيداً' end || ' على ' || fam
        || coalesce('، ف' || case when u.gender = 'f' then 'تحملين' else 'تحمل' end || ' لقب «' || case when u.gender = 'f' then 'سيدة ' else 'سيد ' end || seat || '» ما دامت العائلة تملك مقرّها', '')
        || '. ول' || case when u.gender = 'f' then 'كِ' else 'ك' end || ' أن ' || case when u.gender = 'f' then 'تفتتحي' else 'تفتتح' end || ' تحالف العائلة وتعيّن حماة قلاعها.')::text);
    if old is not null then
      perform maester_letter(old, '§lord:' || jsonb_build_object('gain', false, 'k', 'head', 'family', p_family, 'fam', fam,
        'text', 'انتقلت سيادة ' || fam || ' إلى ' || u.username || ' بأمر المايستر الأكبر.')::text);
    end if;
  end if;
end $$;

create or replace function admin_depose_family_head(p_family text) returns void
language plpgsql security definer set search_path = public as $$
declare old profiles; fam text; nid uuid;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select name_ar into fam from families where code = p_family;
  select p.* into old from family_heads h join profiles p on p.id = h.id where h.family_code = p_family;
  if not found then raise exception 'لا سيد لهذه العائلة'; end if;
  delete from family_head_override where family_code = p_family;
  insert into family_head_bans (user_id, family_code) values (old.id, p_family) on conflict (user_id) do update set family_code = excluded.family_code, set_at = now();
  select p.id into nid from profiles p where p.family_code = p_family and not p.is_admin and not p.banned and p.id <> old.id
    and not exists (select 1 from family_head_bans b where b.user_id = p.id) order by p.influence desc, p.created_at limit 1;
  delete from family_heads where family_code = p_family;
  if nid is not null then insert into family_heads (family_code, id) values (p_family, nid); end if;
  perform maester_letter(old.id, '§lord:' || jsonb_build_object('gain', false, 'k', 'head', 'family', p_family, 'fam', fam,
    'text', 'عزل' || case when old.gender = 'f' then 'كِ' else 'ك' end || ' المايستر الأكبر عن سيادة ' || fam || '.')::text);
  if nid is not null then
    perform maester_letter(nid, '§lord:' || jsonb_build_object('gain', true, 'k', 'head', 'family', p_family,
      'title', (select (case when gender = 'f' then 'سيدة ' else 'سيد ' end) from profiles where id = nid) || coalesce((select name_ar from castles where home_family = p_family and owner_family = p_family order by sort limit 1), fam),
      'text', 'صارت إليك سيادة ' || fam || ' بأمر المايستر الأكبر. ولك أن تفتتح تحالف العائلة وتعيّن حماة قلاعها.')::text);
  end if;
end $$;

create or replace function admin_unban_family_head(p_user uuid) returns void language plpgsql security definer set search_path = public as $$
begin if not is_admin() then raise exception 'غير مصرح'; end if; delete from family_head_bans where user_id = p_user; end $$;
grant execute on function admin_players(), admin_inactive(int), admin_delete_players(uuid[]), admin_set_family_head(text, uuid), admin_depose_family_head(text), admin_unban_family_head(uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.refresh_region_lords()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare k uuid; r record; first_rl boolean; first_fh boolean;
begin
    create temp table if not exists _old_rl (region text, id uuid) on commit drop;
  create temp table if not exists _old_fh (family_code text, id uuid) on commit drop;
  delete from _old_rl; delete from _old_fh;
  insert into _old_rl select region, id from region_lords;
  insert into _old_fh select family_code, id from family_heads;
  first_rl := not exists (select 1 from lords_meta); first_fh := first_rl;

  delete from region_lords;
  insert into region_lords (region, id, influence)
    select distinct on (x.region) x.region, x.id, x.influence from (
      select f.region, p.id, p.influence, p.created_at, (ap.atk + ap.def) pw
      from profiles p join families f on f.code = p.family_code cross join lateral army_power(p.id) ap
      where not p.is_admin and not p.banned and f.region <> 'أراضي التاج') x
    where x.pw > 0
    order by x.region, x.pw desc, x.influence desc, x.created_at;
  delete from family_heads;
  insert into family_heads (family_code, id)
    select o.family_code, o.user_id from family_head_override o join profiles p on p.id = o.user_id
    where p.family_code = o.family_code and not p.banned;
  insert into family_heads (family_code, id)
    select distinct on (p.family_code) p.family_code, p.id from profiles p
    where not p.is_admin and not p.banned and p.family_code is not null
      and not exists (select 1 from family_heads h where h.family_code = p.family_code)
      and not exists (select 1 from family_head_bans b where b.user_id = p.id)
    order by p.family_code, p.influence desc, p.created_at;

  -- سادة الممالك
  if not first_rl then
    for r in select n.region, n.id new_id, o.id old_id, np.username new_name, np.gender ng, op.gender og, t.title_m, t.title_f, np.family_code nfam, op.family_code ofam
             from region_lords n left join _old_rl o on o.region = n.region
             join profiles np on np.id = n.id left join profiles op on op.id = o.id
             left join region_titles t on t.region = n.region
             where o.id is distinct from n.id loop
      perform maester_letter(r.new_id, '§lord:' || jsonb_build_object('gain', true, 'k', 'realm', 'family', r.nfam,
        'title', case when r.ng = 'f' then coalesce(r.title_f, 'سيدة ' || r.region) else coalesce(r.title_m, 'سيد ' || r.region) end,
        'text', case when r.ng = 'f' then 'صار جيشكِ أقوى جيوش ' || r.region || '، فصرتِ منذ اليوم ' || coalesce(r.title_f, 'سيدة ' || r.region) || '.'
        else 'صار جيشك أقوى جيوش ' || r.region || '، فصرت منذ اليوم ' || coalesce(r.title_m, 'سيد ' || r.region) || '.' end)::text);
      if r.old_id is not null then
        perform maester_letter(r.old_id, '§lord:' || jsonb_build_object('gain', false, 'k', 'realm', 'family', r.ofam, 'fam', r.region,
          'text', 'انتقلت سيادة ' || r.region || ' إلى ' || r.new_name || '، إذ صار جيش' || case when r.ng = 'f' then 'ها' else 'ه' end || ' أقوى. والسيادة على المملكة لأقوى جيوشها.')::text);
      end if;
    end loop;
  end if;

  -- سادة العائلات
  if not first_fh then
    for r in select n.family_code, n.id new_id, o.id old_id, np.username new_name, np.gender ng, op.gender og, f.name_ar fam,
                    (select c.name_ar from castles c where c.home_family = n.family_code and c.owner_family = n.family_code order by c.sort limit 1) seat
             from family_heads n left join _old_fh o on o.family_code = n.family_code
             join profiles np on np.id = n.id left join profiles op on op.id = o.id join families f on f.code = n.family_code
             where o.id is distinct from n.id loop
      perform maester_letter(r.new_id, '§lord:' || jsonb_build_object('gain', true, 'k', 'head', 'family', r.family_code,
        'title', case when r.seat is not null then (case when r.ng = 'f' then 'سيدة ' else 'سيد ' end) || r.seat else (case when r.ng = 'f' then 'سيدة ' else 'سيد ' end) || r.fam end,
        'text', case when r.ng = 'f' then 'صار نفوذكِ الأعلى بين ' || r.fam || '، فصرتِ سيدة العائلة'
          || coalesce('، وتحملين لقب «سيدة ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولكِ أن تفتتحي تحالف العائلة وتعيّني حماة قلاعها.'
        else 'صار نفوذك الأعلى بين ' || r.fam || '، فصرت سيد العائلة'
          || coalesce('، وتحمل لقب «سيد ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولك أن تفتتح تحالف العائلة وتعيّن حماة قلاعها.' end)::text);
      if r.old_id is not null then
        perform maester_letter(r.old_id, '§lord:' || jsonb_build_object('gain', false, 'k', 'head', 'family', r.family_code, 'fam', r.fam,
          'text', 'انتقلت سيادة ' || r.fam || ' إلى ' || r.new_name || '، إذ صار نفوذ' || case when r.ng = 'f' then 'ها' else 'ه' end || ' أعلى في العائلة. والسيادة تعود لمن يعلو نفوذه.')::text);
      end if;
    end loop;
  end if;
  insert into lords_meta values (1) on conflict do nothing;
end $function$;

CREATE OR REPLACE FUNCTION public.families_roster()
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r json;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  with m as (
    select p.id, p.username, p.gender, p.family_code, p.influence, p.created_at, p.last_seen,
           (select c.name_ar from castles c where c.holder_id = p.id limit 1) castle
    from profiles p where not p.is_admin and not p.banned and p.family_code is not null)
  select coalesce(json_agg(x order by x.members desc, x.sort), '[]'::json) into r from (
    select f.code, f.name_ar, f.region, f.sort, count(m.id) members,
           (select count(*) from castles c where c.owner_family = f.code) castles,
           json_agg(json_build_object('id', m.id, 'name', m.username, 'gender', m.gender, 'castle', m.castle, 'influence', m.influence, 'seen', m.last_seen, 'head', m.id = (select h.id from family_heads h where h.family_code = f.code), 'banned_head', exists (select 1 from family_head_bans b where b.user_id = m.id))
                    order by m.influence desc, m.created_at) list
    from families f join m on m.family_code = f.code
    group by f.code, f.name_ar, f.region, f.sort) x;
  return r;
end $function$;

select 'تم' as "إدارة العائلات";
