-- خريطة وستروس: مواقع القلاع وأسماء الممالك، مخفية عن اللاعبين حتى ينشرها المايستر
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values ('map_public', 0, 'الخريطة منشورة للاعبين (1) أو مخفية (0)', 'general', 99, 0, 1)
on conflict (key) do nothing;

create table if not exists map_positions (castle_id int primary key references castles(id) on delete cascade, x real not null, y real not null,
  size real not null default 1, label text not null default 'zoom' check (label in ('always', 'zoom', 'hide')), updated_at timestamptz not null default now());
create table if not exists map_labels (k text primary key, x real not null, y real not null, size real not null default 15);
alter table map_positions enable row level security;
alter table map_labels enable row level security;
revoke all on map_positions, map_labels from anon, authenticated;

insert into map_positions (castle_id, x, y, size, label)
  select (e->>'id')::int, (e->>'x')::real, (e->>'y')::real, (e->>'s')::real, e->>'l' from jsonb_array_elements('[{"id": 1, "x": 300.3, "y": 459.9, "s": 1.6, "l": "always"}, {"id": 2, "x": 389.3, "y": 437.3, "s": 1, "l": "zoom"}, {"id": 3, "x": 108.7, "y": 477.1, "s": 1, "l": "zoom"}, {"id": 4, "x": 329.8, "y": 560.5, "s": 1, "l": "zoom"}, {"id": 5, "x": 184.8, "y": 309.0, "s": 1, "l": "zoom"}, {"id": 6, "x": 458.6, "y": 379.6, "s": 1, "l": "zoom"}, {"id": 7, "x": 214.9, "y": 406.5, "s": 1, "l": "zoom"}, {"id": 8, "x": 207.3, "y": 552.8, "s": 1, "l": "zoom"}, {"id": 9, "x": 257.9, "y": 668.0, "s": 1, "l": "zoom"}, {"id": 10, "x": 252.6, "y": 506.7, "s": 1, "l": "zoom"}, {"id": 11, "x": 452.3, "y": 516.6, "s": 1, "l": "zoom"}, {"id": 12, "x": 394.3, "y": 608.4, "s": 1, "l": "zoom"}, {"id": 13, "x": 376.0, "y": 513.3, "s": 1, "l": "zoom"}, {"id": 14, "x": 378.1, "y": 348.3, "s": 1, "l": "zoom"}, {"id": 15, "x": 195.5, "y": 475.4, "s": 1, "l": "zoom"}, {"id": 16, "x": 504.6, "y": 923.0, "s": 1.6, "l": "always"}, {"id": 17, "x": 487.2, "y": 933.6, "s": 1, "l": "zoom"}, {"id": 18, "x": 496.2, "y": 987.1, "s": 1, "l": "zoom"}, {"id": 19, "x": 495.8, "y": 963.8, "s": 1, "l": "zoom"}, {"id": 20, "x": 431.5, "y": 931.3, "s": 1, "l": "zoom"}, {"id": 21, "x": 409.3, "y": 970.4, "s": 1, "l": "zoom"}, {"id": 22, "x": 481.8, "y": 973.8, "s": 1, "l": "zoom"}, {"id": 23, "x": 525.6, "y": 878.5, "s": 1, "l": "zoom"}, {"id": 24, "x": 351.2, "y": 984.8, "s": 1, "l": "zoom"}, {"id": 25, "x": 388.8, "y": 958.1, "s": 1, "l": "zoom"}, {"id": 26, "x": 347.8, "y": 853.8, "s": 1, "l": "zoom"}, {"id": 27, "x": 270.8, "y": 847.8, "s": 1, "l": "zoom"}, {"id": 28, "x": 241.6, "y": 825.5, "s": 1, "l": "zoom"}, {"id": 29, "x": 260.3, "y": 865.4, "s": 1.6, "l": "always"}, {"id": 30, "x": 329.8, "y": 867.8, "s": 1, "l": "zoom"}, {"id": 31, "x": 309.8, "y": 886.6, "s": 1, "l": "zoom"}, {"id": 32, "x": 288.4, "y": 776.0, "s": 1, "l": "zoom"}, {"id": 33, "x": 217.6, "y": 764.5, "s": 1, "l": "zoom"}, {"id": 34, "x": 385.0, "y": 894.8, "s": 1, "l": "zoom"}, {"id": 35, "x": 348.1, "y": 891.7, "s": 1, "l": "zoom"}, {"id": 36, "x": 263.7, "y": 804.3, "s": 1, "l": "zoom"}, {"id": 37, "x": 479.9, "y": 1104.7, "s": 1.6, "l": "always"}, {"id": 38, "x": 523.9, "y": 1085.8, "s": 1, "l": "zoom"}, {"id": 39, "x": 520.4, "y": 1188.3, "s": 1, "l": "zoom"}, {"id": 40, "x": 479.7, "y": 1063.5, "s": 1, "l": "zoom"}, {"id": 41, "x": 466.4, "y": 1078.9, "s": 1, "l": "zoom"}, {"id": 42, "x": 326.9, "y": 1173.0, "s": 1, "l": "zoom"}, {"id": 43, "x": 383.2, "y": 1154.1, "s": 1, "l": "zoom"}, {"id": 44, "x": 437.6, "y": 1139.0, "s": 1, "l": "zoom"}, {"id": 45, "x": 308.1, "y": 1145.6, "s": 1, "l": "zoom"}, {"id": 46, "x": 407.6, "y": 1137.3, "s": 1, "l": "zoom"}, {"id": 47, "x": 499.5, "y": 1170.6, "s": 1, "l": "zoom"}, {"id": 48, "x": 128.0, "y": 761.1, "s": 1, "l": "zoom"}, {"id": 49, "x": 132.3, "y": 814.1, "s": 1, "l": "zoom"}, {"id": 50, "x": 120.3, "y": 822.1, "s": 1.6, "l": "always"}, {"id": 51, "x": 67.5, "y": 784.1, "s": 1, "l": "zoom"}, {"id": 52, "x": 87.4, "y": 791.6, "s": 1, "l": "zoom"}, {"id": 53, "x": 75.9, "y": 831.8, "s": 1, "l": "zoom"}, {"id": 54, "x": 43.4, "y": 616.5, "s": 1, "l": "zoom"}, {"id": 55, "x": 161.3, "y": 814.5, "s": 1, "l": "zoom"}, {"id": 56, "x": 155.3, "y": 800.5, "s": 1, "l": "zoom"}, {"id": 58, "x": 327.1, "y": 1320.4, "s": 1, "l": "zoom"}, {"id": 60, "x": 498.0, "y": 1273.9, "s": 1, "l": "zoom"}, {"id": 61, "x": 482.6, "y": 1328.2, "s": 1, "l": "zoom"}, {"id": 62, "x": 218.5, "y": 1314.5, "s": 1, "l": "zoom"}, {"id": 63, "x": 274.8, "y": 1274.3, "s": 1, "l": "zoom"}, {"id": 64, "x": 520.0, "y": 1300.6, "s": 1.6, "l": "always"}, {"id": 65, "x": 264.7, "y": 1240.0, "s": 1, "l": "zoom"}, {"id": 66, "x": 320.9, "y": 1212.2, "s": 1, "l": "zoom"}, {"id": 67, "x": 332.7, "y": 1270.7, "s": 1, "l": "zoom"}, {"id": 68, "x": 194.0, "y": 925.2, "s": 1, "l": "zoom"}, {"id": 69, "x": 158.5, "y": 943.9, "s": 1, "l": "zoom"}, {"id": 70, "x": 135.1, "y": 959.5, "s": 1, "l": "zoom"}, {"id": 71, "x": 148.5, "y": 1029.2, "s": 1, "l": "zoom"}, {"id": 72, "x": 101.8, "y": 919.4, "s": 1, "l": "zoom"}, {"id": 73, "x": 106.1, "y": 1045.6, "s": 1, "l": "zoom"}, {"id": 74, "x": 113.1, "y": 973.5, "s": 1.6, "l": "always"}, {"id": 75, "x": 177.5, "y": 906.6, "s": 1, "l": "zoom"}, {"id": 76, "x": 140.8, "y": 887.6, "s": 1, "l": "zoom"}, {"id": 77, "x": 177.2, "y": 869.0, "s": 1, "l": "zoom"}, {"id": 78, "x": 173.0, "y": 989.1, "s": 1, "l": "zoom"}, {"id": 79, "x": 177.7, "y": 1181.7, "s": 1.6, "l": "always"}, {"id": 80, "x": 294.2, "y": 1118.7, "s": 1, "l": "zoom"}, {"id": 81, "x": 116.4, "y": 1085.6, "s": 1, "l": "zoom"}, {"id": 82, "x": 250.6, "y": 1173.5, "s": 1, "l": "zoom"}, {"id": 83, "x": 185.6, "y": 1216.2, "s": 1, "l": "zoom"}, {"id": 84, "x": 209.0, "y": 1067.8, "s": 1, "l": "zoom"}, {"id": 85, "x": 80.3, "y": 1354.4, "s": 1, "l": "zoom"}, {"id": 86, "x": 133.4, "y": 1198.1, "s": 1, "l": "zoom"}, {"id": 87, "x": 149.4, "y": 1276.3, "s": 1, "l": "zoom"}, {"id": 88, "x": 141.5, "y": 1224.0, "s": 1, "l": "zoom"}, {"id": 89, "x": 281.5, "y": 1052.1, "s": 1, "l": "zoom"}, {"id": 90, "x": 163.9, "y": 1069.8, "s": 1, "l": "zoom"}, {"id": 91, "x": 154.9, "y": 1089.4, "s": 1, "l": "zoom"}, {"id": 92, "x": 420.9, "y": 785.2, "s": 1.6, "l": "always"}, {"id": 93, "x": 484.8, "y": 772.6, "s": 1, "l": "zoom"}, {"id": 94, "x": 466.8, "y": 784.6, "s": 1, "l": "zoom"}, {"id": 95, "x": 500.0, "y": 829.7, "s": 1, "l": "zoom"}, {"id": 96, "x": 459.5, "y": 842.6, "s": 1, "l": "zoom"}, {"id": 97, "x": 374.7, "y": 652.8, "s": 1, "l": "zoom"}, {"id": 98, "x": 420.9, "y": 729.7, "s": 1, "l": "zoom"}, {"id": 99, "x": 471.0, "y": 811.9, "s": 1, "l": "zoom"}, {"id": 100, "x": 449.7, "y": 778.4, "s": 1, "l": "zoom"}, {"id": 101, "x": 536.5, "y": 710.1, "s": 1, "l": "zoom"}]'::jsonb) e
  where exists (select 1 from castles where id = (e->>'id')::int)
on conflict (castle_id) do nothing;
insert into map_labels (k, x, y, size)
  select e->>'k', (e->>'x')::real, (e->>'y')::real, (e->>'s')::real from jsonb_array_elements('[{"k": "الشمال", "x": 300.0, "y": 441.3, "s": 26}, {"k": "أراضي التاج", "x": 457.2, "y": 950.5, "s": 15}, {"k": "أراضي الثالوث", "x": 296.6, "y": 843.5, "s": 15}, {"k": "أراضي العاصفة", "x": 439.4, "y": 1131.0, "s": 15}, {"k": "جزر الحديد", "x": 108.0, "y": 751.8, "s": 15}, {"k": "دورن", "x": 359.9, "y": 1281.6, "s": 26}, {"k": "أراضي الغرب", "x": 147.8, "y": 949.8, "s": 15}, {"k": "منطقة المرعى", "x": 179.9, "y": 1162.1, "s": 26}, {"k": "وادي آرن", "x": 468.5, "y": 769.8, "s": 15}]'::jsonb) e
on conflict (k) do nothing;

-- بيانات الخريطة: للمايستر دائماً، وللاعبين بعد النشر فقط
create or replace function map_data() returns json language sql stable security definer set search_path = public as $$
  select case when gs('map_public') >= 1 or is_admin() then json_build_object('public', gs('map_public') >= 1,
    'pos', (select coalesce(json_agg(json_build_object('id', castle_id, 'x', x, 'y', y, 's', size, 'l', label)), '[]'::json) from map_positions),
    'labels', (select coalesce(json_agg(json_build_object('k', k, 'x', x, 'y', y, 's', size)), '[]'::json) from map_labels)) end $$;
grant execute on function map_data() to anon, authenticated;

create or replace function admin_map_save(p_pos jsonb, p_labels jsonb) returns json language plpgsql security definer set search_path = public as $$
declare e jsonb; n int := 0;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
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
create or replace function admin_map_publish(p_on boolean) returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update game_settings set value = case when p_on then 1 else 0 end where key = 'map_public';
end $$;
grant execute on function admin_map_save(jsonb, jsonb), admin_map_publish(boolean) to authenticated;

select (select count(*) from map_positions) as "قلاع على الخريطة", (select value from game_settings where key = 'map_public') as "منشورة";
