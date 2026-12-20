-- ===== الحسابات الخاملة لا تُحسب في العائلة =====
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('inactive_days', 14, 'يُعدّ اللاعب خاملاً إذا غاب هذه الأيام (لا يُحسب في امتلاء العائلة والقلاع والتحالف)', 'site', 90, 3, 90)
on conflict (key) do nothing;

create or replace function family_active_count(p_family text) returns int
language sql stable security definer set search_path = public as $$
  select count(*)::int from profiles where family_code = p_family and not is_admin and not banned
    and coalesce(last_seen, created_at) > now() - make_interval(days => gs('inactive_days')::int) $$;

CREATE OR REPLACE FUNCTION public.check_signup(p_first text, p_family text)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare fam families; n int; mx int; uname text;
begin
  p_first := trim(p_first);
  if p_first is null or p_first !~ '^[ء-يa-zA-Z]{2,15}$' then
    return json_build_object('ok', false, 'error', 'الاسم الأول كلمة واحدة من 2 إلى 15 حرفاً، بدون أرقام أو رموز');
  end if;
  select * into fam from families where code = p_family;
  if not found then return json_build_object('ok', false, 'error', 'اختر عائلة'); end if;
  select coalesce(max(member_no), 0) into mx from profiles where family_code = p_family;
  n := family_active_count(p_family);
  if n >= 30 then return json_build_object('ok', false, 'error', 'هذه العائلة ممتلئة (30 لاعباً)، اختر عائلة أخرى'); end if;
  uname := full_player_name(p_first, fam.name_ar);
  if exists (select 1 from profiles where lower(username) = lower(uname)) then
    return json_build_object('ok', false, 'error', 'الاسم «' || uname || '» مأخوذ، اختر اسماً أول آخر');
  end if;
  return json_build_object('ok', true, 'name', uname, 'login_code', p_family || '_' || (mx + 1));
end $function$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare fn text; fc text; gd text; fam families; n int; mx int; uname text;
begin
  -- حساب المايستر الأكبر: بلا عائلة، ويُنشأ مرة واحدة فقط بالمفتاح السري
  if new.raw_user_meta_data ? 'setup_key' then
    if exists (select 1 from profiles where is_admin) then raise exception 'maester exists'; end if;
    if encode(sha256(convert_to(coalesce(new.raw_user_meta_data->>'setup_key',''), 'UTF8')), 'hex')
       <> 'd7c8266e7cd4d3606e41c6455e5327fb648842116e267389ee609193c11ee1d3' then
      raise exception 'invalid setup key';
    end if;
    insert into profiles (id, username, login_code, is_admin) values (new.id, 'المايستر الأكبر', 'grand_maester', true);
    return new;
  end if;

  if gs('signups_open') = 0 or gs('maintenance') = 1 then raise exception 'signups closed'; end if;
  fn := trim(new.raw_user_meta_data->>'first_name');
  fc := new.raw_user_meta_data->>'family_code';
  gd := new.raw_user_meta_data->>'gender';
  if gd is null or gd not in ('m','f') then raise exception 'gender required'; end if;
  if fn is null or fn !~ '^[ء-يa-zA-Z]{2,15}$' then raise exception 'invalid first name'; end if;
  select * into fam from families where code = fc for update;
  if not found then raise exception 'family not found'; end if;
  select coalesce(max(member_no), 0) into mx from profiles where family_code = fc;
  n := family_active_count(fc);
  if n >= 30 then raise exception 'family full'; end if;
  uname := full_player_name(fn, fam.name_ar);
  if exists (select 1 from profiles where lower(username) = lower(uname)) then raise exception 'name taken'; end if;

  insert into profiles (id, username, first_name, family_code, member_no, login_code, is_admin, gender, treasury_stars)
  values (new.id, uname, fn, fc, mx + 1, fc || '_' || (mx + 1), false, gd, gs('start_treasury')::bigint);
  if gs('start_peasants') > 0 then insert into armies (user_id, unit, quantity) values (new.id, 'peasants', gs('start_peasants')::int); end if;
  if gst('welcome_msg') <> '' and maester_id() is not null then
    insert into direct_messages (from_id, to_id, body, kind) values (maester_id(), new.id, gst('welcome_msg'), 'welcome');
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.families_with_counts()
 RETURNS TABLE(code text, name_ar text, region text, sort integer, members integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select f.code, f.name_ar, f.region, f.sort,
         family_active_count(f.code)
  from families f order by f.sort, f.name_ar
$function$;

CREATE OR REPLACE FUNCTION public.family_castle_cap(p_family text)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select least(gs('castle_max'), greatest(gs('castle_min'),
    floor(family_active_count(p_family) / gs('castle_per_members'))))::int $function$;

CREATE OR REPLACE FUNCTION public.alliance_open()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; n int;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'لا يفتتح التحالف إلا سيد العائلة'; end if;
  if not exists (select 1 from castles where home_family = me.family_code and owner_family = me.family_code) then
    raise exception 'لا يُفتتح التحالف إلا والعائلة تملك مقرها الرئيسي'; end if;
  n := family_active_count(me.family_code);
  if n <= gs('alliance_min') then raise exception 'يُفتتح التحالف حين يزيد أفراد العائلة على %', gs('alliance_min')::int; end if;
  insert into family_alliances (family_code, opened_by) values (me.family_code, me.id) on conflict do nothing;
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, null,
    case when me.gender = 'f' then 'افتتحت ' else 'افتتح ' end || me.username || ' تحالف «' || alliance_name(me.family_code) || '».');
end $function$;

CREATE OR REPLACE FUNCTION public.my_alliance()
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; hid uuid; n int; r json;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin or me.family_code is null then return null; end if;
  hid := family_head_id(me.family_code);
  n := family_active_count(me.family_code);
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
end $function$;

grant execute on function family_active_count(text) to anon, authenticated;
select 'تم' as "الخاملون";
