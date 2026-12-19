-- هدايا المايستر: للاعب واحد أو للجميع، وتشمل النفوذ
create or replace function gift_apply(p_player uuid, st bigint, w int, i int, g int, h int, u jsonb, inf int) returns void
language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if st > 0 then update profiles set treasury_stars = treasury_stars + st where id = p_player; end if;
  if w + i + g + h > 0 then perform add_resources(p_player, w, i, g, h); end if;
  for k in select jsonb_object_keys(coalesce(u, '{}'::jsonb)) loop
    insert into armies (user_id, unit, quantity) values (p_player, k, (u->>k)::int)
      on conflict (user_id, unit) do update set quantity = armies.quantity + (u->>k)::int;
  end loop;
  if inf > 0 then perform inf_tag('gift', null); update profiles set influence = influence + inf where id = p_player; end if;
end $$;
revoke execute on function gift_apply(uuid, bigint, int, int, int, int, jsonb, int) from public, anon, authenticated;

create or replace function gift_clean_units(p_units jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare u jsonb := '{}'::jsonb; k text; q int;
begin
  if p_units is null then return u; end if;
  for k in select jsonb_object_keys(p_units) loop
    q := greatest(0, coalesce((p_units->>k)::int, 0));
    if q > 0 and exists (select 1 from units where code = k) then u := u || jsonb_build_object(k, q); end if;
  end loop;
  return u;
end $$;

drop function if exists admin_gift(uuid, bigint, jsonb, jsonb, text);
create or replace function admin_gift(p_player uuid, p_stars bigint, p_res jsonb, p_units jsonb, p_note text default null, p_influence int default 0) returns void
language plpgsql security definer set search_path = public as $$
declare t profiles; w int := greatest(0, coalesce((p_res->>'wood')::int, 0)); i int := greatest(0, coalesce((p_res->>'iron')::int, 0));
        g int := greatest(0, coalesce((p_res->>'grain')::int, 0)); h int := greatest(0, coalesce((p_res->>'horses')::int, 0));
        st bigint := greatest(0, coalesce(p_stars, 0)); inf int := greatest(0, coalesce(p_influence, 0)); u jsonb := gift_clean_units(p_units); payload jsonb;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into t from profiles where id = p_player for update;
  if not found or t.is_admin then raise exception 'اللاعب غير موجود'; end if;
  if st = 0 and w + i + g + h = 0 and u = '{}'::jsonb and inf = 0 then raise exception 'حدّد ما تريد إرساله'; end if;
  perform gift_apply(p_player, st, w, i, g, h, u, inf);
  payload := jsonb_build_object('maester', true, 'stars', st, 'wood', w, 'iron', i, 'grain', g, 'horses', h, 'units', u, 'inf', inf, 'note', nullif(trim(coalesce(p_note, '')), ''));
  insert into direct_messages (from_id, to_id, body) values (maester_id(), p_player, '§gift:' || payload::text);
  perform log_act(p_player, 'admin', 'هدية من المايستر الأكبر: ' || payload::text);
end $$;

create or replace function admin_gift_all(p_stars bigint, p_res jsonb, p_units jsonb, p_influence int default 0, p_note text default null) returns int
language plpgsql security definer set search_path = public as $$
declare w int := greatest(0, coalesce((p_res->>'wood')::int, 0)); i int := greatest(0, coalesce((p_res->>'iron')::int, 0));
        g int := greatest(0, coalesce((p_res->>'grain')::int, 0)); h int := greatest(0, coalesce((p_res->>'horses')::int, 0));
        st bigint := greatest(0, coalesce(p_stars, 0)); inf int := greatest(0, coalesce(p_influence, 0)); u jsonb := gift_clean_units(p_units);
        payload text; r record; n int := 0; m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if st = 0 and w + i + g + h = 0 and u = '{}'::jsonb and inf = 0 then raise exception 'حدّد ما تريد إرساله'; end if;
  payload := '§gift:' || jsonb_build_object('maester', true, 'all', true, 'stars', st, 'wood', w, 'iron', i, 'grain', g, 'horses', h, 'units', u, 'inf', inf, 'note', nullif(trim(coalesce(p_note, '')), ''))::text;
  for r in select id from profiles where not is_admin and not banned loop
    perform gift_apply(r.id, st, w, i, g, h, u, inf);
    insert into direct_messages (from_id, to_id, body) values (m, r.id, payload);
    n := n + 1;
  end loop;
  perform log_act(null, 'admin', 'هدية لكل اللاعبين (' || n || '): ' || payload);
  return n;
end $$;

create or replace function admin_players_count() returns int
language sql stable security definer set search_path = public as $$ select case when is_admin() then (select count(*)::int from profiles where not is_admin and not banned) end $$;
grant execute on function admin_gift(uuid, bigint, jsonb, jsonb, text, int), admin_gift_all(bigint, jsonb, jsonb, int, text), admin_players_count() to authenticated;
select 'تم' as "هدايا المايستر";
