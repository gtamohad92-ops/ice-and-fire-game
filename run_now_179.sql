-- معاينة المايستر: يرى البلاط الملكي وحرب الممالك كما يراهما الملك (للمشاهدة فقط)
create or replace function admin_as_king() returns json
language plpgsql security definer set search_path = public as $$
declare kid uuid := king_id(); c1 text; c2 text; c3 text; r json;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if kid is null then raise exception 'العرش شاغر الآن'; end if;
  c1 := current_setting('request.jwt.claim.sub', true); c2 := current_setting('request.jwt.claims', true); c3 := current_setting('test.uid', true);
  perform set_config('request.jwt.claim.sub', kid::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', kid, 'role', 'authenticated')::text, true);
  perform set_config('test.uid', kid::text, true);
  r := json_build_object('king', (select json_build_object('id', id, 'name', username, 'gender', gender) from profiles where id = kid),
    'my_court', my_court(), 'decrees_for_me', decrees_for_me(), 'king_hand_info', king_hand_info(),
    'king_pardon_info', king_pardon_info(), 'king_hand_candidates', king_hand_candidates(), 'kw_info', kw_info());
  perform set_config('request.jwt.claim.sub', coalesce(c1, ''), true);
  perform set_config('request.jwt.claims', coalesce(c2, ''), true);
  perform set_config('test.uid', coalesce(c3, ''), true);
  return r;
end $$;
grant execute on function admin_as_king() to authenticated;
select 'تم' as "معاينة الملك";
