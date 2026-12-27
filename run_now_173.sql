-- هدية لسادة الممالك دفعة واحدة (تصل كل واحد منهم في محادثة المايستر الأكبر)
create or replace function admin_region_lords_list() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'region', l.region, 'family_code', p.family_code) order by l.region), '[]'::json)
          from region_lords l join profiles p on p.id = l.id where not p.banned);
end $$;

create or replace function admin_gift_lords(p_stars bigint, p_res jsonb, p_units jsonb, p_influence int default 0, p_note text default null) returns json
language plpgsql security definer set search_path = public as $$
declare w int := greatest(0, coalesce((p_res->>'wood')::int, 0)); i int := greatest(0, coalesce((p_res->>'iron')::int, 0));
        g int := greatest(0, coalesce((p_res->>'grain')::int, 0)); h int := greatest(0, coalesce((p_res->>'horses')::int, 0));
        st bigint := greatest(0, coalesce(p_stars, 0)); inf int := greatest(0, coalesce(p_influence, 0)); u jsonb := gift_clean_units(p_units);
        payload text; r record; names text[] := '{}'; m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if st = 0 and w + i + g + h = 0 and u = '{}'::jsonb and inf = 0 then raise exception 'حدّد ما تريد إرساله'; end if;
  payload := '§gift:' || jsonb_build_object('maester', true, 'stars', st, 'wood', w, 'iron', i, 'grain', g, 'horses', h, 'units', u, 'inf', inf, 'note', nullif(trim(coalesce(p_note, '')), ''))::text;
  for r in select distinct p.id, p.username from region_lords l join profiles p on p.id = l.id where not p.banned and not p.is_admin loop
    perform gift_apply(r.id, st, w, i, g, h, u, inf);
    insert into direct_messages (from_id, to_id, body) values (m, r.id, payload);
    names := names || r.username;
  end loop;
  if array_length(names, 1) is null then raise exception 'لا سادة ممالك الآن'; end if;
  perform log_act(null, 'admin', 'هدية لسادة الممالك (' || array_length(names, 1) || '): ' || payload);
  return to_json(names);
end $$;
grant execute on function admin_region_lords_list(), admin_gift_lords(bigint, jsonb, jsonb, int, text) to authenticated;
select 'تم' as "هدية سادة الممالك";
