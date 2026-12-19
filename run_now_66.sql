-- صندوق المايستر: كل محادثة فيها رسالة منه أو إليه، عدا رسالة الترحيب التلقائية
alter table direct_messages add column if not exists kind text;
update direct_messages d set kind = 'welcome'
  from profiles p where d.to_id = p.id and d.from_id = maester_id() and d.kind is null
  and d.created_at between p.created_at - interval '1 minute' and p.created_at + interval '2 minutes'
  and d.id = (select min(id) from direct_messages x where x.to_id = p.id and x.from_id = maester_id());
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
  select count(*), coalesce(max(member_no), 0) into n, mx from profiles where family_code = fc;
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

drop function if exists admin_mail_threads();
create or replace function admin_mail_threads()
returns table(player uuid, name text, family_code text, family_name text, last_body text, last_at timestamptz, last_mine boolean, unread integer, total integer)
language plpgsql stable security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    with t as (select case when d.from_id = m then d.to_id else d.from_id end p, d.* from direct_messages d
               where m in (d.from_id, d.to_id) and d.kind is distinct from 'welcome'),
    l as (select distinct on (t.p) t.p, t.body, t.created_at, t.from_id = m mine from t order by t.p, t.created_at desc)
    select p.id, p.username, p.family_code, f.name_ar, l.body, l.created_at, l.mine,
      count(*) filter (where t.to_id = m and t.read_at is null)::int, count(*)::int
    from t join profiles p on p.id = t.p join l on l.p = p.id left join families f on f.code = p.family_code
    where not p.is_admin
    group by p.id, p.username, p.family_code, f.name_ar, l.body, l.created_at, l.mine
    order by (count(*) filter (where t.to_id = m and t.read_at is null) > 0) desc, l.created_at desc;
end $$;
grant execute on function admin_mail_threads() to authenticated;
select 'تم' as "صندوق المايستر";
