-- رفع سعة العائلة إلى قيمة في الإعدادات (40)
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('family_max', 40, 'أقصى عدد للاعبين النشطين في العائلة', 'site', 89, 10, 200)
on conflict (key) do nothing;
update game_settings set value = 40 where key = 'family_max';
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
  if n >= gs('family_max') then return json_build_object('ok', false, 'error', 'هذه العائلة ممتلئة، اختر عائلة أخرى'); end if;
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
  if n >= gs('family_max') then raise exception 'family full'; end if;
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

-- السعة للواجهة
create or replace function family_max() returns int language sql stable security definer set search_path = public as $$ select gs('family_max')::int $$;
grant execute on function family_max() to anon, authenticated;
select 'تم' as "سعة العائلة";
