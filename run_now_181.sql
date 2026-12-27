-- كل ما يصل اللاعب يظهر لك في محادثتك معه: رسائل قيّم المباريات، والعباءات الذهبية، والمجلس الحربي
create or replace function admin_player_letters(p_player uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_agg(x order by x.created_at), '[]'::json) from (
    select 'tourney' src, title, body, created_at, seen from tourney_letters where user_id = p_player
    union all select 'gold', title, body, created_at, seen from gold_letters where user_id = p_player
    union all select 'war', title, body, created_at, seen from kw_letters where user_id = p_player
    order by created_at desc limit 300) x);
end $$;
grant execute on function admin_player_letters(uuid) to authenticated;
select 'تم' as "رسائل اللاعب";
