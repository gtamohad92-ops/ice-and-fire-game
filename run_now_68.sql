-- معلومات دورة مقال الأسبوع للمايستر الأكبر وحده
revoke execute on function best_cycle_info() from anon;
create or replace function best_cycle_info() returns json
language plpgsql stable security definer set search_path = public as $$
declare r json;
begin
  if not is_admin() then return null; end if;
  select json_build_object('started_at', c.started_at, 'ends_at', c.ends_at,
    'last', (select json_build_object('id', a.id, 'title', a.title, 'author', p.username, 'family_code', p.family_code, 'chosen_at', b.chosen_at)
             from best_cycles b join articles a on a.id = b.article_id join profiles p on p.id = a.author_id
             where b.chosen_at is not null order by b.chosen_at desc limit 1)) into r
  from best_cycles c where c.chosen_at is null order by c.id desc limit 1;
  return r;
end $$;
select 'تم' as "مقال الأسبوع للمايستر";
