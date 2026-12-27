-- قائمة اللاعبين لاختيار يد الملك (الملك وحده)
create or replace function king_hand_candidates() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if king_id() is distinct from auth.uid() then raise exception 'للملك وحده'; end if;
  return (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code, 'family', f.name_ar) order by p.username), '[]'::json)
          from profiles p left join families f on f.code = p.family_code
          where not p.is_admin and not p.banned and p.id <> auth.uid());
end $$;
grant execute on function king_hand_candidates() to authenticated;
select 'تم' as "قائمة يد الملك";
