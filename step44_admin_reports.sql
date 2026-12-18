-- ===== تقارير القادة للمايستر: كل رسائل الانتصار والهزيمة كما تصل اللاعبين =====
create or replace function admin_battle_feed(p_before bigint default null) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(x order by x.id desc) from (
    select b.*, pa.family_code a_family, pa.gender a_gender, pd.family_code d_family, pd.gender d_gender
    from battles b left join profiles pa on pa.id = b.attacker_id left join profiles pd on pd.id = b.defender_id
    where p_before is null or b.id < p_before order by b.id desc limit 40) x), '[]'::json);
end $$;

create or replace function admin_threat_feed(p_before bigint default null) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(x order by x.id desc) from (
    select t.*, p.username user_name, p.family_code user_family, p.gender user_gender
    from threat_letters t join profiles p on p.id = t.user_id
    where t.kind = 'result' and (p_before is null or t.id < p_before) order by t.id desc limit 40) x), '[]'::json);
end $$;

grant execute on function admin_battle_feed(bigint), admin_threat_feed(bigint) to authenticated;
select 'تم' as "تقارير القادة";
