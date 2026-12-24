-- شجرة المبارزات: شعار عائلة كل لاعب بجانب اسم فارسه
create or replace function tourney_bracket(p_t bigint, p_full boolean) returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('round', m.round, 'slot', m.slot, 'a', m.a, 'b', m.b, 'an', pa.username, 'bn', pb.username, 'ak', ka.name, 'bk', kb.name, 'af', pa.family_code, 'bf', pb.family_code,
    'winner', m.winner, 'sa', m.sa, 'sb', m.sb, 'pa', case when p_full then m.pa end, 'pb', case when p_full then m.pb end,
    'rolls', case when p_full then m.rolls end) order by m.round, m.slot), '[]'::json)
  from tourney_matches m left join profiles pa on pa.id = m.a left join profiles pb on pb.id = m.b
    left join tourney_entries ea on ea.tourney_id = m.tourney_id and ea.user_id = m.a left join tknights ka on ka.user_id = m.a and ea.unit = 'tknight'
    left join tourney_entries eb on eb.tourney_id = m.tourney_id and eb.user_id = m.b left join tknights kb on kb.user_id = m.b and eb.unit = 'tknight'
  where m.tourney_id = p_t $$;
select 'تم' as "شجرة المبارزات";
