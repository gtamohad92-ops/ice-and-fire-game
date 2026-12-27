-- خزائن كل اللاعبين للمايستر الأكبر
create or replace function admin_treasuries() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code, 'family', f.name_ar,
      'stars', p.treasury_stars, 'wood', coalesce(r.wood, 0), 'iron', coalesce(r.iron, 0), 'grain', coalesce(r.grain, 0), 'horses', coalesce(r.horses, 0), 'banned', p.banned)
      order by p.treasury_stars desc, p.username), '[]'::json)
    from profiles p left join families f on f.code = p.family_code left join player_resources r on r.user_id = p.id where not p.is_admin);
end $$;
grant execute on function admin_treasuries() to authenticated;
select 'تم' as "خزائن اللاعبين";
