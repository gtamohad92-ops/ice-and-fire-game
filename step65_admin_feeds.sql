-- تقارير القادة: الجواسيس، والتهديدات كلها، ورسائل المايستر الآلية
create or replace function admin_spy_feed(p_before bigint default null) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(x order by x.id desc) from (
    select m.id, m.castle_name, m.success, m.sent, m.defense, m.army_low, m.army_high, m.holder_name, m.created_at,
           m.created_at > now() - interval '1 day' live,
           s.id spy_id, s.username spy_name, s.family_code s_family, s.gender s_gender, f.name_ar spy_family,
           h.id holder_id, h.family_code h_family, h.gender h_gender
    from spy_missions m join profiles s on s.id = m.spy_id
    left join families f on f.code = m.spy_family left join profiles h on h.id = m.holder_id
    where p_before is null or m.id < p_before order by m.id desc limit 40) x), '[]'::json);
end $$;

create or replace function admin_threat_feed(p_before bigint default null) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(x order by x.id desc) from (
    select t.*, p.username user_name, p.family_code user_family, p.gender user_gender
    from threat_letters t join profiles p on p.id = t.user_id
    where p_before is null or t.id < p_before order by t.id desc limit 40) x), '[]'::json);
end $$;

create or replace function admin_maester_letters(p_before bigint default null) returns json
language plpgsql stable security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(x order by x.id desc) from (
    select d.id, d.body, d.created_at, d.read_at, p.id to_id, p.username to_name, p.family_code to_family
    from direct_messages d join profiles p on p.id = d.to_id
    where d.from_id = m and (p_before is null or d.id < p_before) order by d.id desc limit 40) x), '[]'::json);
end $$;
grant execute on function admin_spy_feed(bigint), admin_threat_feed(bigint), admin_maester_letters(bigint) to authenticated;
select 'تم' as "تقارير القادة";
