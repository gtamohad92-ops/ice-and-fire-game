-- تقارير التهديدات للمايستر: كل إنذار وكل نتيجة لكل قلعة، مع تنبيه
create or replace function admin_threat_reports() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_agg(json_build_object('id', t.id, 'region', t.region, 'warned_at', t.warned_at, 'strikes_at', t.strikes_at, 'status', t.status, 'resolved_at', t.resolved_at,
    'castles', (select coalesce(json_agg(json_build_object('player', p.username, 'user_id', l.user_id, 'family_code', p.family_code, 'castle', l.castle_name,
        'strength', r.strength, 'defense', r.defense, 'repelled', r.repelled, 'loss', r.loss) order by l.castle_name), '[]'::json)
      from threat_letters l join profiles p on p.id = l.user_id
      left join threat_letters r on r.threat_id = l.threat_id and r.user_id = l.user_id and r.castle_name is not distinct from l.castle_name and r.kind = 'result'
      where l.threat_id = t.id and l.kind = 'warn')) order by t.id desc), '[]'::json)
    from (select * from threats order by id desc limit 60) t);
end $$;
grant execute on function admin_threat_reports() to authenticated;

create or replace function launch_all_threats() returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; k int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  for r in select region from threat_schedule loop
    k := start_threat(r.region);
    if k > 0 then n := n + 1; end if;
  end loop;
  return n;
end $$;
grant execute on function launch_all_threats() to authenticated;

do $$ declare src text;
begin
  src := pg_get_functiondef('admin_chat_new'::regproc);
  if position('''threats''' in src) = 0 then
    src := replace(src, '''tknight'', (select count(*)', '''threats'', (select (select count(*) from threats where warned_at > s) + (select count(*) from threats where resolved_at > s) from (select coalesce((select seen_at from admin_seen where k = ''threats''), now() - interval ''1 day'') s) z),' || E'\n    ' || '''tknight'', (select count(*)');
    execute src;
  end if;
  src := pg_get_functiondef('admin_chat_seen'::regproc);
  if position('''threats''' in src) = 0 then
    src := replace(src, '''prison'', ''tknight''', '''prison'', ''tknight'', ''threats''');
    execute src;
  end if;
end $$;
-- نتائج الغارات تقع في موعدها دون انتظار دخول لاعب
do $$ declare src text;
begin
  src := pg_get_functiondef('system_tick()'::regprocedure);
  if position('resolve_threats' in src) = 0 then
    src := replace(src, '  begin perform resolve_tourney();', '  begin perform resolve_threats(); exception when others then insert into auto_event_errors (step, err) values (''resolve_threats'', sqlerrm); end;' || E'\n' || '  begin perform resolve_tourney();');
    execute src;
  end if;
end $$;
select 'تم' as "تقارير التهديدات";
