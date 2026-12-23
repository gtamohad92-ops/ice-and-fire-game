-- أعضاء التحالف للمايستر الأكبر (نافذة المراقبة)
create or replace function admin_alliance_members(p_family text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'gender', p.gender, 'head', p.id = family_head_id(p_family),
      'online', coalesce(p.last_seen, p.created_at) > now() - interval '5 minutes', 'seen', p.last_seen,
      'castle', (select name_ar from castles where holder_id = p.id limit 1)) order by p.influence desc), '[]'::json)
    from alliance_members m join profiles p on p.id = m.user_id where m.family_code = p_family and p.family_code = m.family_code and not p.banned);
end $$;
grant execute on function admin_alliance_members(text) to authenticated;
select 'تم' as "مراقبة التحالف";
