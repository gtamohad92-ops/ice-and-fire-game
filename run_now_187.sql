-- رواتب سادة الممالك: 3 أيائل يومياً لكل سيد مملكة، تُصرف مع رواتب البلاط عند منتصف الليل
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('lord_salary', 21, 'راتب كل سيد مملكة اليومي (بالنجوم، 7 = أيل)', 'king', 4, 0, 100000)
on conflict (key) do nothing;
drop function if exists court_pay(int, uuid, bigint, text, text);
create or replace function court_pay(p_rank int, p_user uuid, p_stars bigint, p_title text, p_extra text default null, p_extra2 text default null) returns void
language plpgsql security definer set search_path = public as $$
declare g text; f boolean;
begin
  if p_user is null or p_stars <= 0 then return; end if;
  if exists (select 1 from court_salary_log where day = muscat_today() and rank = p_rank) then return; end if;
  select gender into g from profiles where id = p_user; f := g = 'f';
  update profiles set treasury_stars = treasury_stars + p_stars where id = p_user;
  insert into court_salary_log (day, rank, user_id, stars) values (muscat_today(), p_rank, p_user, p_stars);
  perform maester_letter(p_user, coalesce(p_extra, '') ||
    case when p_rank = 1 then 'صُرف ل' || case when f then 'جلالتكِ' else 'جلالتك' end || ' راتب العرش لهذا اليوم من خزينة التاج: ' || tn_coins(p_stars) || '. ويُصرف ل' || case when f then 'كِ' else 'ك' end || ' كل يوم ما دم' || case when f then 'تِ' else 'تَ' end || ' على العرش الحديدي.'
         when p_rank = 2 then 'صُرف ل' || case when f then 'كِ' else 'ك' end || ' راتب يد الملك لهذا اليوم من خزينة التاج: ' || tn_coins(p_stars) || '. ويُصرف ل' || case when f then 'كِ' else 'ك' end || ' كل يوم ما دم' || case when f then 'تِ' else 'تَ' end || ' يد الملك.'
         when p_rank >= 100 then 'صُرف ل' || case when f then 'كِ' else 'ك' end || ' راتب سيادة ' || coalesce(p_extra2, '') || ' لهذا اليوم من خزينة التاج: ' || tn_coins(p_stars) || '. ويُصرف ل' || case when f then 'كِ' else 'ك' end || ' كل يوم ما دم' || case when f then 'تِ' else 'تَ' end || ' ' || coalesce(p_title, '') || '.'
         else 'صُرف ل' || case when f then 'كِ' else 'ك' end || ' راتب ' || coalesce(p_title, 'عضو المجلس الصغير') || ' لهذا اليوم من خزينة التاج: ' || tn_coins(p_stars) || '. ويُصرف ل' || case when f then 'كِ' else 'ك' end || ' كل يوم ما دم' || case when f then 'تِ' else 'تَ' end || ' في المجلس الصغير.' end);
end $$;
revoke execute on function court_pay(int, uuid, bigint, text, text, text) from public, anon, authenticated;

create or replace function king_salary() returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  perform court_pay(1, king_id(), gs('king_salary')::bigint, 'الملك');
  for r in select rank, title, id from small_council() where id is not null loop
    perform court_pay(r.rank, r.id, case when r.rank = 2 then gs('hand_salary') else gs('council_salary') end::bigint, r.title);
  end loop;
  for r in select ord, region, title, id from region_lords_list() where id is not null loop
    perform court_pay(100 + r.ord, r.id, gs('lord_salary')::bigint, r.title, null, r.region);
  end loop;
end $$;
revoke execute on function king_salary() from public, anon, authenticated;

do $$
declare d text := pg_get_functiondef('public.admin_court()'::regprocedure);
begin
  if position('''lord'', gs(''lord_salary'')' in d) > 0 then return; end if;
  execute replace(d, '''council'', gs(''council_salary''))', '''council'', gs(''council_salary''), ''lord'', gs(''lord_salary''))');
end $$;
select king_salary();
select 'تم' as "رواتب سادة الممالك",
  (select string_agg(coalesce(p.username, '?') || ': ' || l.stars, '، ' order by l.rank) from court_salary_log l left join profiles p on p.id = l.user_id where l.day = muscat_today() and l.rank >= 100) as "صُرف اليوم لسادة الممالك";
