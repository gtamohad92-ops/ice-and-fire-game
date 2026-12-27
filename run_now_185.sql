-- رواتب البلاط اليومية: الملك واليد وأعضاء المجلس الصغير، تُصرف عند منتصف الليل بتوقيت مسقط لمن يشغل المنصب
update game_settings set value = 98, label = 'راتب الملك اليومي (بالنجوم، 49 = قمر)' where key = 'king_salary';
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('hand_salary', 49, 'راتب يد الملك اليومي (بالنجوم)', 'king', 2, 0, 100000),
  ('council_salary', 28, 'راتب كل عضو في المجلس الصغير اليومي (بالنجوم)', 'king', 3, 0, 100000)
on conflict (key) do nothing;

create table if not exists court_salary_log (day date not null, rank int not null, user_id uuid references profiles(id) on delete set null, stars bigint, at timestamptz default now(), primary key (day, rank));
alter table court_salary_log enable row level security;

create or replace function court_pay(p_rank int, p_user uuid, p_stars bigint, p_title text, p_extra text default null) returns void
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
         else 'صُرف ل' || case when f then 'كِ' else 'ك' end || ' راتب ' || coalesce(p_title, 'عضو المجلس الصغير') || ' لهذا اليوم من خزينة التاج: ' || tn_coins(p_stars) || '. ويُصرف ل' || case when f then 'كِ' else 'ك' end || ' كل يوم ما دم' || case when f then 'تِ' else 'تَ' end || ' في المجلس الصغير.' end);
end $$;
revoke execute on function court_pay(int, uuid, bigint, text, text) from public, anon, authenticated;

-- king_salary (في التحديث التلقائي كل 5 دقائق) صار يصرف رواتب البلاط كله مرة كل يوم
create or replace function king_salary() returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  perform court_pay(1, king_id(), gs('king_salary')::bigint, 'الملك');
  for r in select rank, title, id from small_council() where id is not null loop
    perform court_pay(r.rank, r.id, case when r.rank = 2 then gs('hand_salary') else gs('council_salary') end::bigint, r.title);
  end loop;
end $$;
revoke execute on function king_salary() from public, anon, authenticated;

-- اليوم: الملك أخذ راتب اليوم بالقيمة القديمة، فيُستكمل له الفرق، ثم يُصرف للبقية
do $$
declare k uuid := king_id(); paid bigint; diff bigint; f boolean;
begin
  if k is not null and not exists (select 1 from court_salary_log where day = muscat_today() and rank = 1)
     and exists (select 1 from king_log where king_id = k and kind = 'salary' and (at at time zone 'Asia/Muscat')::date = muscat_today()) then
    paid := 49; diff := gs('king_salary')::bigint - paid; f := (select gender from profiles where id = k) = 'f';
    if diff > 0 then
      update profiles set treasury_stars = treasury_stars + diff where id = k;
      perform maester_letter(k, 'رُفع راتب العرش، فصُرف ل' || case when f then 'جلالتكِ' else 'جلالتك' end || ' فرق راتب هذا اليوم من خزينة التاج: ' || tn_coins(diff) || '. ويُصرف ل' || case when f then 'كِ' else 'ك' end || ' من الغد راتب العرش كاملاً: ' || tn_coins(gs('king_salary')::bigint) || ' كل يوم.');
    end if;
    insert into court_salary_log (day, rank, user_id, stars) values (muscat_today(), 1, k, gs('king_salary')::bigint);
  end if;
end $$;
select king_salary();
select 'تم' as "رواتب البلاط",
  (select string_agg(coalesce(p.username, '?') || ': ' || l.stars, '، ' order by l.rank) from court_salary_log l left join profiles p on p.id = l.user_id where l.day = muscat_today()) as "صُرف اليوم";
