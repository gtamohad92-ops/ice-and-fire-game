-- الهجمات: 10 في اليوم، 30 دقيقة بين كل هجمتين، و3 ساعات قبل مهاجمة الشخص نفسه
-- المقالات: 6 في اليوم. ومؤقت يراه اللاعب
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('attack_gap_minutes', 30, 'الدقائق بين كل هجمتين للاعب', 'war', 3, 0, 1440),
  ('same_target_hours', 3, 'الساعات قبل أن يهاجم اللاعب الشخص نفسه مرة أخرى', 'war', 4, 0, 168)
on conflict (key) do nothing;
update game_settings set value = 10 where key = 'attacks_per_day';
update game_settings set value = 6 where key in ('articles_per_day', 'articles_rewarded_per_day');

create or replace function wait_txt(p timestamptz) returns text language sql stable as $$
  select case when m >= 60 then (m / 60) || ' ساعة' || case when m % 60 > 0 then ' و' || (m % 60) || ' دقيقة' else '' end else greatest(m, 1) || ' دقيقة' end
  from (select ceil(extract(epoch from (p - now())) / 60)::int m) z $$;

create or replace function battles_gate() returns trigger language plpgsql security definer set search_path = public as $$
declare t timestamptz; nm text;
begin
  if auth.uid() is null or new.attacker_id is distinct from auth.uid() or is_admin() then return new; end if;
  select max(created_at) + make_interval(mins => gs('attack_gap_minutes')::int) into t from battles where attacker_id = new.attacker_id;
  if t > now() then raise exception 'هجمتك التالية بعد %', wait_txt(t); end if;
  if new.defender_id is not null then
    select max(created_at) + make_interval(hours => gs('same_target_hours')::int) into t from battles where attacker_id = new.attacker_id and defender_id = new.defender_id;
    if t > now() then
      select username into nm from profiles where id = new.defender_id;
      raise exception 'تستطيع مهاجمة % مرة أخرى بعد %', coalesce(nm, 'هذا اللاعب'), wait_txt(t);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists battles_gate on battles;
create trigger battles_gate before insert on battles for each row execute function battles_gate();

create or replace function attack_state() returns json language plpgsql stable security definer set search_path = public as $$
declare u uuid := auth.uid(); n int; mx int := gs('attacks_per_day')::int;
begin
  if u is null then return null; end if;
  select count(*) into n from battles where attacker_id = u and created_at > now() - interval '1 day';
  return json_build_object('used', n, 'max', mx,
    'next_any', (select max(created_at) + make_interval(mins => gs('attack_gap_minutes')::int) from battles where attacker_id = u),
    'reset_at', case when n >= mx then (select created_at + interval '1 day' from battles where attacker_id = u and created_at > now() - interval '1 day' order by created_at offset (n - mx) limit 1) end,
    'targets', (select coalesce(json_object_agg(defender_id, until), '{}'::json) from (
       select defender_id, max(created_at) + make_interval(hours => gs('same_target_hours')::int) until from battles
       where attacker_id = u and defender_id is not null and created_at > now() - make_interval(hours => gs('same_target_hours')::int) group by defender_id) z));
end $$;

create or replace function article_state() returns json language plpgsql stable security definer set search_path = public as $$
declare u uuid := auth.uid(); n int; mx int := gs('articles_per_day')::int;
begin
  if u is null then return null; end if;
  select count(*) into n from articles where author_id = u and created_at > now() - interval '1 day';
  return json_build_object('used', n, 'max', mx,
    'next_at', (select max(created_at) + make_interval(hours => gs('article_gap_hours')::int) from articles where author_id = u and status <> 'rejected'),
    'reset_at', case when n >= mx then (select created_at + interval '1 day' from articles where author_id = u and created_at > now() - interval '1 day' order by created_at offset (n - mx) limit 1) end);
end $$;
grant execute on function attack_state(), article_state() to authenticated;
select 'تم' as "الهجمات والمقالات";
