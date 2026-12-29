-- خانة البطولة: سجل الدورات مع اسم كل دورة وشعارات الأوائل وفرسانهم (لعرضها بالتصميم الجديد)
create or replace function admin_tourney_hist() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_agg(json_build_object('id', h.id, 'title', coalesce(h.title, 'بطولة الفرسان'), 'at', coalesce(h.finished_at, h.starts_at), 'status', h.status, 'note', h.note, 'pot', h.pot,
      'n', (select count(*) from tourney_entries where tourney_id = h.id),
      'crown', h.pot - (select coalesce(sum(prize), 0) from tourney_entries where tourney_id = h.id),
      'top', (select coalesce(json_agg(json_build_object('place', e.place, 'prize', e.prize, 'user_id', e.user_id, 'username', p.username, 'family_code', p.family_code,
          'unit', e.unit, 'knight', case when e.unit = 'tknight' then (select name from tknights where user_id = e.user_id) end) order by e.place, p.username), '[]'::json)
        from tourney_entries e join profiles p on p.id = e.user_id where e.tourney_id = h.id and e.place is not null)) order by h.id desc), '[]'::json)
    from (select * from tourneys where status <> 'open' order by id desc limit 60) h);
end $$;
grant execute on function admin_tourney_hist() to authenticated;
select 'تم' as "سجل البطولات";
