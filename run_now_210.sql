-- التراجع عن «اعتماد بلا مكافأة»: يعود للكاتب كل ما سُحب منه بصمت، ويعود المقال يكسب كغيره
create or replace function admin_unstrip_article(p_id bigint) returns json
language plpgsql security definer set search_path = public as $$
declare a articles; d jsonb; st bigint; inf bigint; cm bigint;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found then raise exception 'المقال غير موجود'; end if;
  if a.stripped_at is null then raise exception 'لم تُسحب مكافأة هذا المقال'; end if;
  d := coalesce(a.stripped, '{}'::jsonb);
  st := coalesce((d->>'coins')::bigint, 0); inf := coalesce((d->>'influence')::bigint, 0);
  perform inf_tag('unstripped', a.title);
  update profiles set treasury_stars = treasury_stars + st, influence = influence + inf where id = a.author_id;
  insert into player_resources (user_id, wood, iron, grain, horses)
    values (a.author_id, coalesce((d->>'wood')::int, 0), coalesce((d->>'iron')::int, 0), coalesce((d->>'grain')::int, 0), coalesce((d->>'horses')::int, 0))
    on conflict (user_id) do update set wood = player_resources.wood + excluded.wood, iron = player_resources.iron + excluded.iron,
      grain = player_resources.grain + excluded.grain, horses = player_resources.horses + excluded.horses;
  cm := coalesce(a.rewarded_comments, 0) * gs('comment_reward')::bigint;
  update articles set no_bonus = false, stripped_at = null, stripped = null, reward_stars = greatest(st - cm, 0), like_reward_stars = 0, influence_total = inf,
    prop_res = jsonb_build_object('wood', coalesce((d->>'wood')::int, 0), 'iron', coalesce((d->>'iron')::int, 0), 'grain', coalesce((d->>'grain')::int, 0), 'horses', coalesce((d->>'horses')::int, 0))
  where id = p_id;
  return d;
end $$;
grant execute on function admin_unstrip_article(bigint) to authenticated;
select 'تم' as "التراجع عن بلا مكافأة";
