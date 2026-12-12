-- الخطوة 8: قائمة كل اللاعبين للمايستر مع إمكانية الحذف

create or replace function admin_players() returns table(
  id uuid, username text, family text, region text, login_code text,
  articles int, words bigint, treasury_stars bigint, created_at timestamptz)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    select p.id, p.username, f.name_ar, f.region, p.login_code,
           count(a.id)::int, coalesce(sum(a.word_count), 0)::bigint, p.treasury_stars, p.created_at
    from profiles p
    left join families f on f.code = p.family_code
    left join articles a on a.author_id = p.id and a.status = 'approved'
    where not p.is_admin
    group by p.id, f.name_ar, f.region
    order by p.created_at desc;
end $$;
grant execute on function admin_players() to authenticated;

-- حذف لاعب نهائياً (حسابه ومقالاته وجيشه وإعجاباته)
create or replace function delete_player(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if exists (select 1 from public.profiles where id = p_id and is_admin) then raise exception 'لا يمكن حذف المايستر'; end if;
  delete from auth.users where id = p_id;
end $$;
grant execute on function delete_player(uuid) to authenticated;
