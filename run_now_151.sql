-- مزايا الملك: راتب يومي، الحرس الملكي، العفو الملكي
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('king_salary', 49, 'راتب الملك اليومي من خزينة التاج (نجوم)', 'king', 1, 0, 100000),
  ('king_guard_pct', 25, 'زيادة دفاع الملك بالحرس الملكي (%)', 'king', 2, 0, 200),
  ('king_pardon_days', 7, 'العفو الملكي مرة كل كم يوم', 'king', 3, 1, 60)
on conflict (key) do nothing;
update game_settings set grp = 'king', sort = 4 where key = 'decree_gift_max';

create table if not exists king_log (id bigserial primary key, king_id uuid references profiles(id) on delete cascade, kind text not null, body text, at timestamptz not null default now());
create index if not exists king_log_k on king_log (king_id, kind, at desc);
alter table king_log enable row level security;

create or replace function king_id() returns uuid language sql stable security definer set search_path = public as $$
  select id from court_snapshot where rk = 1 limit 1 $$;
grant execute on function king_id() to anon, authenticated;

-- الحرس الملكي: دفاع الملك أعلى ما دام على العرش
create or replace function army_power(p_user uuid, out atk bigint, out def bigint)
language sql security definer stable set search_path = public as $$
  select x.a, case when p_user = king_id() then (x.d * (100 + gs('king_guard_pct')) / 100)::bigint else x.d end
  from (select coalesce(sum(a.quantity * u.attack), 0)::bigint a, coalesce(sum(a.quantity * u.defense), 0)::bigint d
        from armies a join units u on u.code = a.unit where a.user_id = p_user) x $$;

-- الراتب الملكي: مرة كل يوم
create or replace function king_salary() returns void language plpgsql security definer set search_path = public as $$
declare k uuid := king_id(); s bigint := gs('king_salary')::bigint;
begin
  if k is null or s <= 0 then return; end if;
  if exists (select 1 from king_log where king_id = k and kind = 'salary' and (at at time zone 'Asia/Muscat')::date = muscat_today()) then return; end if;
  update profiles set treasury_stars = treasury_stars + s where id = k;
  insert into king_log (king_id, kind, body) values (k, 'salary', 'راتب العرش ' || s || ' نجمة');
  perform maester_letter(k, 'وصلك راتب العرش لهذا اليوم من خزينة التاج: ' || coalesce(tn_coins(s), s || ' نجمة') || '. ويصلك كل يوم ما دمت على العرش الحديدي.');
end $$;
revoke execute on function king_salary() from public, anon, authenticated;
do $$ declare src text;
begin
  src := pg_get_functiondef('system_tick()'::regprocedure);
  if position('king_salary' in src) = 0 then
    src := replace(src, '  begin perform resolve_tourney();', '  begin perform king_salary(); exception when others then insert into auto_event_errors (step, err) values (''king_salary'', sqlerrm); end;' || E'\n' || '  begin perform resolve_tourney();');
    execute src;
  end if;
end $$;

-- العفو الملكي
create or replace function king_pardon_info() returns json language plpgsql stable security definer set search_path = public as $$
declare k uuid := king_id(); last timestamptz;
begin
  if k is null or k is distinct from auth.uid() then return null; end if;
  select max(at) into last from king_log where king_id = k and kind = 'pardon';
  return json_build_object('next_at', case when last is null then null else last + make_interval(days => gs('king_pardon_days')::int) end, 'days', gs('king_pardon_days'),
    'targets', (select coalesce(json_agg(json_build_object('id', o.id, 'name', o.username, 'family_code', o.family_code, 'n', z.n, 'jails', z.jails) order by z.n desc), '[]'::json)
      from (select c.owner, sum(c.n) n, string_agg(distinct p.username, '، ') jails from captures c join profiles p on p.id = c.captor where c.status = 'held' group by c.owner) z join profiles o on o.id = z.owner));
end $$;
create or replace function king_pardon(p_owner uuid) returns int language plpgsql security definer set search_path = public as $$
declare k uuid := king_id(); kn text; kg text; last timestamptz; c captures; n int := 0; on_ text;
begin
  if k is null or k is distinct from auth.uid() then raise exception 'العفو للملك وحده'; end if;
  select max(at) into last from king_log where king_id = k and kind = 'pardon';
  if last is not null and last > now() - make_interval(days => gs('king_pardon_days')::int) then raise exception 'العفو الملكي التالي بعد %', wait_txt(last + make_interval(days => gs('king_pardon_days')::int)); end if;
  select username, gender into kn, kg from profiles where id = k;
  select username into on_ from profiles where id = p_owner;
  for c in select * from captures where owner = p_owner and status = 'held' for update loop
    update captures set status = 'freed', closed_at = now(), note = 'عفو ملكي' where id = c.id;
    perform cap_return(c);
    perform cap_letter(c.captor, 'freed', c, c.owner, 'أصدر ' || case when kg = 'f' then 'الملكة ' else 'الملك ' end || kn || ' عفواً ملكياً عن أسرى ' || on_ || '، فأُطلق سراحهم من سجنك.');
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'لا أسرى لهذا اللاعب'; end if;
  perform cap_letter(p_owner, 'back', c, c.captor, 'أصدر ' || case when kg = 'f' then 'الملكة ' else 'الملك ' end || kn || ' عفواً ملكياً عن رجالك الأسرى، فعادوا كلهم إلى جيشك دون فدية.');
  insert into king_log (king_id, kind, body) values (k, 'pardon', 'عفا عن أسرى ' || on_);
  insert into news (body, kind) values ('عفا ' || case when kg = 'f' then 'الملكة ' else 'الملك ' end || kn || ' عن أسرى ' || on_, 'maester');
  return n;
end $$;
grant execute on function king_pardon_info(), king_pardon(uuid) to authenticated;
select 'تم' as "مزايا الملك";
