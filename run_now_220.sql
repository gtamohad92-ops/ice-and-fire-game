-- الخريطة: تبدأ فارغة من القلاع، ويضعها المايستر واحدة واحدة. والحفظ يحفظ ما على الخريطة كما هو، فتُحذف القلاع التي أزالها
delete from map_positions;

create or replace function admin_map_save(p_pos jsonb, p_labels jsonb) returns json language plpgsql security definer set search_path = public as $$
declare e jsonb; n int := 0;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  delete from map_positions where castle_id not in (select (t.v->>'id')::int from jsonb_array_elements(coalesce(p_pos, '[]'::jsonb)) as t(v));
  for e in select * from jsonb_array_elements(coalesce(p_pos, '[]'::jsonb)) loop
    insert into map_positions (castle_id, x, y, size, label, updated_at)
      values ((e->>'id')::int, (e->>'x')::real, (e->>'y')::real, greatest(0.4, least(4, coalesce((e->>'s')::real, 1))), coalesce(nullif(e->>'l', ''), 'zoom'), now())
      on conflict (castle_id) do update set x = excluded.x, y = excluded.y, size = excluded.size, label = excluded.label, updated_at = now();
    n := n + 1;
  end loop;
  for e in select * from jsonb_array_elements(coalesce(p_labels, '[]'::jsonb)) loop
    insert into map_labels (k, x, y, size) values (e->>'k', (e->>'x')::real, (e->>'y')::real, greatest(6, least(60, coalesce((e->>'s')::real, 15))))
      on conflict (k) do update set x = excluded.x, y = excluded.y, size = excluded.size;
  end loop;
  return json_build_object('saved', n);
end $$;
grant execute on function admin_map_save(jsonb, jsonb) to authenticated;

select (select count(*) from map_positions) as "قلاع على الخريطة", 'تم' as "الخريطة فارغة";
