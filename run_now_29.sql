-- شغّل هذا الملف كاملاً مرة واحدة (نظرة المايستر العامة)
-- الخطوة 35: عدد اللاعبين والمتصلين الآن، إحصاءات السوق، والتحكم المباشر بالنفوذ

alter table profiles add column if not exists last_seen timestamptz;

-- يُستدعى من صفحة اللاعب كل دقيقتين ليُعرف أنه متصل
create or replace function touch_seen() returns void
language sql security definer set search_path = public as $$
  update profiles set last_seen = now() where id = auth.uid() and (last_seen is null or last_seen < now() - interval '60 seconds')
$$;
grant execute on function touch_seen() to authenticated;

create or replace function admin_overview() returns json
language plpgsql stable security definer set search_path = public as $$
declare d timestamptz := date_trunc('day', now() at time zone 'Asia/Muscat') at time zone 'Asia/Muscat';
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'players',  (select count(*) from profiles where not is_admin),
    'online',   (select count(*) from profiles where not is_admin and last_seen > now() - interval '5 minutes'),
    'today',    (select count(*) from profiles where not is_admin and last_seen >= d),
    'new_today',(select count(*) from profiles where not is_admin and created_at >= d),
    'banned',   (select count(*) from profiles where not is_admin and banned),
    'articles', (select count(*) from articles where status = 'approved'),
    'held',     (select count(*) from castles where holder_id is not null),
    'castles',  (select count(*) from castles),
    'online_list', (select coalesce(json_agg(json_build_object('id', id, 'name', username, 'family', family_code, 'seen', last_seen) order by last_seen desc), '[]'::json)
                    from profiles where not is_admin and last_seen > now() - interval '5 minutes'));
end $$;
grant execute on function admin_overview() to authenticated;

-- ما يملكه اللاعبون من كل وحدة، وكم اشتُري منها اليوم
create or replace function admin_market_stats() returns table(unit text, total bigint, owners bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select a.unit, sum(a.quantity)::bigint, count(*) filter (where a.quantity > 0)::bigint
    from armies a join profiles p on p.id = a.user_id where not p.is_admin group by a.unit;
end $$;
grant execute on function admin_market_stats() to authenticated;

-- قائمة النفوذ وتعيينه مباشرة
create or replace function admin_influence_list() returns table(id uuid, username text, family_code text, influence bigint, banned boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select p.id, p.username, p.family_code, p.influence, p.banned from profiles p where not p.is_admin order by p.influence desc, p.username;
end $$;
grant execute on function admin_influence_list() to authenticated;

create or replace function admin_set_influence(p_id uuid, p_value bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_value < 0 then raise exception 'النفوذ لا يكون سالباً'; end if;
  update profiles set influence = p_value where id = p_id and not is_admin;
  if not found then raise exception 'اللاعب غير موجود'; end if;
end $$;
grant execute on function admin_set_influence(uuid, bigint) to authenticated;

select 'تم تجهيز نظرة المايستر' as "النتيجة";
