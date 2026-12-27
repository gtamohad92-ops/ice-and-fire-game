-- الملك يكرّم المملكة المنتصرة في حرب الممالك: هدية من خزينة التاج لكل متبرع، ومرسوم يُعلن في المغدفة
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('kw_king_gift', 49, 'تكريم الملك: هدية كل متبرع في المملكة المنتصرة (بالنجوم، 49 = قمر)', 'kwar', 90, 0, 100000)
on conflict (key) do nothing;
create table if not exists kw_honors (battle_id bigint primary key references kw_battles(id) on delete cascade, king uuid, gift bigint, donors int, created_at timestamptz default now());
alter table kw_honors enable row level security;

create or replace function king_kw_honor(p_battle bigint) returns int
language plpgsql security definer set search_path = public as $$
declare b kw_battles; k profiles; g bigint := gs('kw_king_gift'); n int := 0; r record; loser text; t text;
begin
  select * into k from profiles where id = auth.uid();
  if king_id() is distinct from k.id then raise exception 'تكريم المنتصرين للملك وحده'; end if;
  select * into b from kw_battles where id = p_battle;
  if not found or b.status <> 'done' or b.winner is null then raise exception 'المعركة لم تُحسم بعد'; end if;
  if exists (select 1 from kw_honors where battle_id = p_battle) then raise exception 'كُرّم المنتصرون في هذه المعركة من قبل'; end if;
  loser := case when b.winner = b.attacker then b.defender else b.attacker end;
  t := case when k.gender = 'f' then 'كرّمت الملكة ' else 'كرّم الملك ' end || k.username || ' جيش ' || b.winner || ' على نصره على ' || loser ||
       '، وأمر' || case when k.gender = 'f' then 'ت' else '' end || ' لكل من تبرع بجنوده فيه بهدية من خزينة التاج: ' || tn_coins(g) || '.';
  for r in select distinct user_id from kw_donations where season_id = b.season_id and region = b.winner loop
    if g > 0 then update profiles set treasury_stars = treasury_stars + g where id = r.user_id; end if;
    perform kw_letter(r.user_id, 'مرسوم ملكي: تكريم المنتصرين', t, 'win');
    n := n + 1;
  end loop;
  insert into kw_honors (battle_id, king, gift, donors) values (p_battle, k.id, g, n);
  perform kw_letter(null, 'كرّم الملك المنتصرين', t || ' عدد المكرّمين: ' || n || '.', 'report');
  insert into news (body, kind) values (case when k.gender = 'f' then 'كرّمت الملكة ' else 'كرّم الملك ' end || k.username || ' جيش ' || b.winner || ' على نصره في حرب الممالك', 'war');
  return n;
end $$;
grant execute on function king_kw_honor(bigint) to authenticated;

do $$
declare d text := pg_get_functiondef('public.kw_info()'::regprocedure); n text;
begin
  if position('kw_honors' in d) > 0 then return; end if;
  n := replace(d, '''winner'', b.winner, ''a_losses''', '''winner'', b.winner, ''honored'', exists (select 1 from kw_honors h where h.battle_id = b.id), ''a_losses''');
  if n = d then raise exception 'لم يُعثر على موضع التعديل في kw_info'; end if;
  execute n;
end $$;
select 'تم' as "تكريم الملك";
