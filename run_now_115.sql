-- ===== بطولة الفرسان الأسبوعية =====
create table if not exists tourneys (
  id bigserial primary key, starts_at timestamptz not null, status text not null default 'open', reg_open boolean not null default true,
  fee bigint not null, crown_add bigint not null, pot bigint not null default 0, champion uuid references profiles(id) on delete set null,
  created_at timestamptz not null default now(), finished_at timestamptz, note text);
create table if not exists tourney_entries (
  tourney_id bigint not null references tourneys(id) on delete cascade, user_id uuid not null references profiles(id) on delete cascade,
  unit text not null, power int not null, paid bigint not null, created_at timestamptz not null default now(),
  place int, out_round int, prize bigint not null default 0, primary key (tourney_id, user_id));
create table if not exists tourney_matches (
  id bigserial primary key, tourney_id bigint not null references tourneys(id) on delete cascade, round int not null, slot int not null,
  a uuid, b uuid, pa int, pb int, winner uuid, sa int not null default 0, sb int not null default 0, rolls jsonb not null default '[]');
create index if not exists tm_t on tourney_matches (tourney_id, round, slot);
create index if not exists te_user on tourney_entries (user_id);
alter table tourneys enable row level security; alter table tourney_entries enable row level security; alter table tourney_matches enable row level security;

insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('tourney_on', 1, 'البطولات تعمل (1 نعم، 0 موقوفة)', 'tourney', 1, 0, 1),
  ('tourney_day', 5, 'يوم البطولة (0 الأحد … 5 الجمعة، 6 السبت)', 'tourney', 2, 0, 6),
  ('tourney_hour', 21, 'ساعة البطولة بتوقيت مسقط (0–23)', 'tourney', 3, 0, 23),
  ('tourney_close_hours', 24, 'يُغلق التسجيل قبل البطولة بكم ساعة', 'tourney', 4, 0, 168),
  ('tourney_fee', 49, 'رسوم الدخول (نجوم)', 'tourney', 5, 0, 1000000),
  ('tourney_add', 490, 'ما تضيفه الخزينة إلى الجائزة (نجوم)', 'tourney', 6, 0, 10000000),
  ('tourney_p1', 50, 'نصيب الأول من الجائزة (%)', 'tourney', 7, 0, 100),
  ('tourney_p2', 25, 'نصيب الثاني (%)', 'tourney', 8, 0, 100),
  ('tourney_p3', 10, 'نصيب كل من الثالث والرابع (%)', 'tourney', 9, 0, 100),
  ('tourney_luck', 10, 'أكبر رقم في رمية الحظ', 'tourney', 10, 1, 100),
  ('tourney_min', 4, 'أقل عدد للمشاركين حتى تقام البطولة', 'tourney', 11, 2, 1000),
  ('tourney_pw_light', 1, 'قوة الخيالة الخفيفة في البطولة', 'tourney', 12, 0, 100),
  ('tourney_pw_knight', 2, 'قوة الفرسان المدرعين في البطولة', 'tourney', 13, 0, 100),
  ('tourney_pw_kg', 3, 'قوة الحرس الشخصي في البطولة', 'tourney', 14, 0, 100)
on conflict (key) do nothing;

create or replace function tourney_power(p_unit text) returns int language sql stable security definer set search_path = public as $$
  select (case p_unit when 'light_cavalry' then gs('tourney_pw_light') when 'knights' then gs('tourney_pw_knight') when 'kingsguard' then gs('tourney_pw_kg') end)::int $$;

create or replace function tourney_next_time() returns timestamptz language plpgsql stable security definer set search_path = public as $$
declare d date := (now() at time zone 'Asia/Muscat')::date; c timestamptz;
begin
  for i in 0..15 loop
    c := ((d + i)::timestamp + make_interval(hours => gs('tourney_hour')::int)) at time zone 'Asia/Muscat';
    if extract(dow from d + i) = gs('tourney_day') and c > greatest(now() + interval '2 hours', coalesce((select max(starts_at) from tourneys), now()) + interval '1 day') then return c; end if;
  end loop;
  return now() + interval '7 days';
end $$;

create or replace function tourney_current() returns tourneys language plpgsql security definer set search_path = public as $$
declare t tourneys;
begin
  select * into t from tourneys where status = 'open' order by id desc limit 1;
  if not found and gs('tourney_on') = 1 then
    insert into tourneys (starts_at, fee, crown_add) values (tourney_next_time(), gs('tourney_fee')::bigint, gs('tourney_add')::bigint) returning * into t;
  end if;
  return t;
end $$;

create or replace function tourney_refund_all(p_t bigint, p_msg text) returns void language plpgsql security definer set search_path = public as $$
declare e record;
begin
  for e in select * from tourney_entries where tourney_id = p_t loop
    update profiles set treasury_stars = treasury_stars + e.paid where id = e.user_id;
    perform maester_letter(e.user_id, p_msg || ' ورُدّت إلى خزينتك رسوم الدخول: ' || e.paid || ' نجمة.');
  end loop;
end $$;

create or replace function tourney_run(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
declare t tourneys; n int; sz int := 1; r int := 1; ids uuid[]; nxt uuid[]; a uuid; b uuid; pa int; pb int; ra int; rb int; wa int; wb int;
  rl jsonb; w uuid; l uuid; lk int := greatest(1, gs('tourney_luck')::int); e record; pz bigint; nm text; nm2 text; g text; fin_l uuid; semi uuid[] := '{}'; s int;
begin
  select * into t from tourneys where id = p_id and status = 'open' for update;
  if not found then return; end if;
  select count(*) into n from tourney_entries where tourney_id = t.id;
  if n < greatest(2, gs('tourney_min')::int) then
    update tourneys set status = 'cancelled', finished_at = now(), note = 'لم يكتمل العدد' where id = t.id;
    perform tourney_refund_all(t.id, 'لم يكتمل عدد المشاركين في بطولة الفرسان، فأُلغيت.');
    return;
  end if;
  update tourneys set pot = (select coalesce(sum(paid), 0) from tourney_entries where tourney_id = t.id) + t.crown_add where id = t.id returning * into t;
  while sz < n loop sz := sz * 2; end loop;
  select array_agg(user_id order by random()) into ids from tourney_entries where tourney_id = t.id;
  -- توزيع الاستراحات على أول الشجرة حتى لا يلتقي فراغان
  nxt := '{}';
  for i in 1..sz/2 loop
    nxt := nxt || ids[i];
    nxt := nxt || case when i <= n - sz/2 then ids[sz/2 + i] else null end;
  end loop;
  ids := nxt;
  while coalesce(array_length(ids, 1), 0) > 1 loop
    nxt := '{}'; s := 0;
    for i in 1..array_length(ids, 1) by 2 loop
      s := s + 1; a := ids[i]; b := ids[i + 1];
      if b is null or a is null then
        w := coalesce(a, b);
        insert into tourney_matches (tourney_id, round, slot, a, b, winner) values (t.id, r, s, a, b, w);
        nxt := nxt || w; continue;
      end if;
      select power into pa from tourney_entries where tourney_id = t.id and user_id = a;
      select power into pb from tourney_entries where tourney_id = t.id and user_id = b;
      wa := 0; wb := 0; rl := '[]';
      while wa < 2 and wb < 2 loop
        ra := 1 + floor(random() * lk)::int; rb := 1 + floor(random() * lk)::int;
        rl := rl || jsonb_build_object('a', ra, 'b', rb, 'ta', ra + pa, 'tb', rb + pb);
        if ra + pa > rb + pb then wa := wa + 1; elsif rb + pb > ra + pa then wb := wb + 1; end if;
      end loop;
      w := case when wa = 2 then a else b end; l := case when wa = 2 then b else a end;
      insert into tourney_matches (tourney_id, round, slot, a, b, pa, pb, winner, sa, sb, rolls) values (t.id, r, s, a, b, pa, pb, w, wa, wb, rl);
      update tourney_entries set out_round = r where tourney_id = t.id and user_id = l;
      nxt := nxt || w;
    end loop;
    ids := nxt; r := r + 1;
  end loop;
  w := ids[1];
  update tourney_entries set place = 1, out_round = null where tourney_id = t.id and user_id = w;
  select case when m.winner = m.a then m.b else m.a end into fin_l from tourney_matches m where m.tourney_id = t.id and m.round = r - 1 and m.a is not null and m.b is not null;
  if fin_l is not null then update tourney_entries set place = 2 where tourney_id = t.id and user_id = fin_l; end if;
  if r - 2 >= 1 then
    select coalesce(array_agg(case when m.winner = m.a then m.b else m.a end), '{}') into semi from tourney_matches m where m.tourney_id = t.id and m.round = r - 2 and m.a is not null and m.b is not null;
    update tourney_entries set place = 3 where tourney_id = t.id and user_id = any(semi);
  end if;
  update tourney_entries set prize = floor(t.pot * (case place when 1 then gs('tourney_p1') when 2 then gs('tourney_p2') when 3 then gs('tourney_p3') else 0 end) / 100)
    where tourney_id = t.id and place is not null;
  update profiles p set treasury_stars = treasury_stars + e2.prize from tourney_entries e2 where e2.tourney_id = t.id and e2.user_id = p.id and e2.prize > 0;
  update tourneys set status = 'done', finished_at = now(), champion = w where id = t.id;
  -- الرسائل
  for e in select te.*, (select max(round) from tourney_matches where tourney_id = t.id) as maxr from tourney_entries te where te.tourney_id = t.id loop
    if e.place = 1 then
      perform maester_letter(e.user_id, 'انتهت بطولة الفرسان، وكنت بطلها. نلت لقب «بطل البطولة» حتى البطولة القادمة، وجائزتك ' || e.prize || ' نجمة أُضيفت إلى خزينتك.');
    else
      select p.username, m.sa, m.sb, m.a into nm, wa, wb, a from tourney_matches m join profiles p on p.id = m.winner
        where m.tourney_id = t.id and (m.a = e.user_id or m.b = e.user_id) and m.winner <> e.user_id limit 1;
      perform maester_letter(e.user_id, 'انتهت بطولة الفرسان. خسرت' || coalesce(' أمام ' || nm || ' بنتيجة ' || case when a = e.user_id then wa || '–' || wb else wb || '–' || wa end, '') ||
        case when e.place = 2 then ' في المبارزة الأخيرة، وجئت في المركز الثاني' when e.place = 3 then ' في نصف النهائي' else ' في الجولة ' || coalesce(e.out_round, 1) end || '.' ||
        case when e.prize > 0 then ' وجائزتك ' || e.prize || ' نجمة أُضيفت إلى خزينتك.' else '' end);
    end if;
  end loop;
  select username, gender into nm, g from profiles where id = w;
  select username into nm2 from profiles where id = fin_l;
  insert into news (body, kind) values (nm || case when g = 'f' then ' فازت' else ' فاز' end || ' ببطولة الفرسان' || coalesce('، وجاء ' || nm2 || ' في المركز الثاني', ''), 'maester');
end $$;

create or replace function resolve_tourney() returns void language plpgsql security definer set search_path = public as $$
declare t tourneys;
begin
  select * into t from tourneys where status = 'open' and starts_at <= now() order by id limit 1 for update skip locked;
  if found then perform tourney_run(t.id); end if;
  perform tourney_current();
end $$;

-- ربطها بالأحداث التلقائية
do $$ declare src text;
begin
  src := pg_get_functiondef('auto_events'::regproc);
  if position('resolve_tourney' in src) = 0 then
    src := replace(src, 'perform resolve_campaigns();', 'perform resolve_campaigns();' || chr(10) || '  perform resolve_tourney();');
    execute src;
  end if;
end $$;

-- اللاعب
create or replace function tourney_bracket(p_t bigint, p_full boolean) returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('round', m.round, 'slot', m.slot, 'a', m.a, 'b', m.b, 'an', pa.username, 'bn', pb.username,
    'winner', m.winner, 'sa', m.sa, 'sb', m.sb, 'pa', case when p_full then m.pa end, 'pb', case when p_full then m.pb end,
    'rolls', case when p_full then m.rolls end) order by m.round, m.slot), '[]'::json)
  from tourney_matches m left join profiles pa on pa.id = m.a left join profiles pb on pb.id = m.b where m.tourney_id = p_t $$;

create or replace function tourney_info() returns json language plpgsql security definer set search_path = public as $$
declare me profiles; t tourneys; last tourneys; my tourney_entries;
begin
  select * into me from profiles where id = auth.uid();
  if not found then return null; end if;
  perform resolve_tourney();
  select * into t from tourneys where status = 'open' order by id desc limit 1;
  select * into last from tourneys where status = 'done' order by finished_at desc limit 1;
  if t.id is not null then select * into my from tourney_entries where tourney_id = t.id and user_id = me.id; end if;
  return json_build_object('on', gs('tourney_on') = 1, 'treasury', me.treasury_stars,
    'cur', case when t.id is null then null else json_build_object('id', t.id, 'starts_at', t.starts_at, 'close_at', t.starts_at - make_interval(hours => gs('tourney_close_hours')::int),
      'reg', t.reg_open and now() < t.starts_at - make_interval(hours => gs('tourney_close_hours')::int), 'fee', t.fee,
      'pot', (select coalesce(sum(paid), 0) from tourney_entries where tourney_id = t.id) + t.crown_add,
      'count', (select count(*) from tourney_entries where tourney_id = t.id), 'min', gs('tourney_min')) end,
    'mine', case when my.user_id is null then null else json_build_object('unit', my.unit) end,
    'units', (select json_object_agg(u.code, coalesce(a.quantity, 0)) from units u left join armies a on a.user_id = me.id and a.unit = u.code where u.code in ('light_cavalry', 'knights', 'kingsguard')),
    'last', case when last.id is null then null else json_build_object('id', last.id, 'at', last.finished_at, 'pot', last.pot, 'champion', last.champion,
      'cn', (select username from profiles where id = last.champion), 'bracket', tourney_bracket(last.id, false),
      'me', (select json_build_object('place', place, 'out', out_round, 'prize', prize) from tourney_entries where tourney_id = last.id and user_id = me.id)) end);
end $$;

create or replace function tourney_champion() returns uuid language sql stable security definer set search_path = public as $$
  select champion from tourneys where status = 'done' order by finished_at desc limit 1 $$;

create or replace function tourney_join(p_unit text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles; t tourneys; pw int;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  if gs('tourney_on') <> 1 then raise exception 'البطولات موقوفة الآن'; end if;
  t := tourney_current();
  if t.id is null or not t.reg_open or now() >= t.starts_at - make_interval(hours => gs('tourney_close_hours')::int) then raise exception 'التسجيل في البطولة مغلق'; end if;
  if exists (select 1 from tourney_entries where tourney_id = t.id and user_id = me.id) then raise exception 'أنت مسجل في هذه البطولة'; end if;
  pw := tourney_power(p_unit);
  if pw is null then raise exception 'اختر فارسك'; end if;
  if coalesce((select quantity from armies where user_id = me.id and unit = p_unit), 0) < 1 then raise exception 'لا تملك هذا الفارس في جيشك'; end if;
  if me.treasury_stars < t.fee then raise exception 'خزينتك لا تكفي لرسوم الدخول'; end if;
  update profiles set treasury_stars = treasury_stars - t.fee where id = me.id;
  insert into tourney_entries (tourney_id, user_id, unit, power, paid) values (t.id, me.id, p_unit, pw, t.fee);
end $$;

create or replace function tourney_leave() returns void language plpgsql security definer set search_path = public as $$
declare t tourneys; e tourney_entries;
begin
  select * into t from tourneys where status = 'open' order by id desc limit 1;
  if t.id is null or now() >= t.starts_at - make_interval(hours => gs('tourney_close_hours')::int) then raise exception 'لا يمكن الانسحاب بعد إغلاق التسجيل'; end if;
  delete from tourney_entries where tourney_id = t.id and user_id = auth.uid() returning * into e;
  if e.user_id is null then raise exception 'لست مسجلاً'; end if;
  update profiles set treasury_stars = treasury_stars + e.paid where id = e.user_id;
end $$;

-- المايستر
create or replace function admin_tourney() returns json language plpgsql security definer set search_path = public as $$
declare t tourneys;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  perform resolve_tourney();
  select * into t from tourneys where status = 'open' order by id desc limit 1;
  return json_build_object('on', gs('tourney_on') = 1, 'p1', gs('tourney_p1'), 'p2', gs('tourney_p2'), 'p3', gs('tourney_p3'),
    'cur', case when t.id is null then null else json_build_object('id', t.id, 'starts_at', t.starts_at, 'reg_open', t.reg_open,
      'close_at', t.starts_at - make_interval(hours => gs('tourney_close_hours')::int), 'fee', t.fee, 'add', t.crown_add,
      'fees', (select coalesce(sum(paid), 0) from tourney_entries where tourney_id = t.id),
      'entries', (select coalesce(json_agg(json_build_object('user_id', e.user_id, 'username', p.username, 'family_code', p.family_code, 'unit', e.unit,
         'power', e.power, 'paid', e.paid, 'at', e.created_at) order by e.created_at), '[]'::json) from tourney_entries e join profiles p on p.id = e.user_id where e.tourney_id = t.id)) end,
    'history', (select coalesce(json_agg(json_build_object('id', h.id, 'at', coalesce(h.finished_at, h.starts_at), 'status', h.status, 'pot', h.pot, 'note', h.note,
        'n', (select count(*) from tourney_entries where tourney_id = h.id),
        'top', (select json_agg(json_build_object('username', p.username, 'place', e.place, 'prize', e.prize) order by e.place) from tourney_entries e join profiles p on p.id = e.user_id where e.tourney_id = h.id and e.place is not null),
        'crown', h.pot - (select coalesce(sum(prize), 0) from tourney_entries where tourney_id = h.id)) order by h.id desc), '[]'::json)
      from (select * from tourneys where status <> 'open' order by id desc limit 60) h));
end $$;

create or replace function admin_tourney_bracket(p_id bigint) returns json language plpgsql stable security definer set search_path = public as $$
begin if not is_admin() then raise exception 'غير مصرح'; end if; return tourney_bracket(p_id, true); end $$;

create or replace function admin_tourney_action(p_action text, p_at timestamptz default null, p_user uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare t tourneys; e tourney_entries;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_action = 'on' then update game_settings set value = 1 where key = 'tourney_on'; perform tourney_current(); return; end if;
  if p_action = 'off' then update game_settings set value = 0 where key = 'tourney_on'; return; end if;
  select * into t from tourneys where status = 'open' order by id desc limit 1 for update;
  if t.id is null then raise exception 'لا بطولة قائمة الآن'; end if;
  if p_action = 'reg_open' then update tourneys set reg_open = true where id = t.id;
  elsif p_action = 'reg_close' then update tourneys set reg_open = false where id = t.id;
  elsif p_action = 'start' then perform tourney_run(t.id); perform tourney_current();
  elsif p_action = 'postpone' then
    if p_at is null or p_at <= now() then raise exception 'اختر موعداً قادماً'; end if;
    update tourneys set starts_at = p_at where id = t.id;
  elsif p_action = 'cancel' then
    update tourneys set status = 'cancelled', finished_at = now(), note = 'ألغاها المايستر' where id = t.id;
    perform tourney_refund_all(t.id, 'أُلغيت بطولة الفرسان هذا الأسبوع.');
    perform tourney_current();
  elsif p_action = 'kick' then
    delete from tourney_entries where tourney_id = t.id and user_id = p_user returning * into e;
    if e.user_id is null then raise exception 'اللاعب غير مسجل'; end if;
    update profiles set treasury_stars = treasury_stars + e.paid where id = e.user_id;
    perform maester_letter(e.user_id, 'استُبعدت من بطولة الفرسان هذا الأسبوع، ورُدّت إلى خزينتك رسوم الدخول: ' || e.paid || ' نجمة.');
  else raise exception 'أمر غير معروف'; end if;
end $$;

grant execute on function tourney_info(), tourney_join(text), tourney_leave(), tourney_champion(), admin_tourney(), admin_tourney_bracket(bigint), admin_tourney_action(text, timestamptz, uuid) to authenticated;
select (tourney_current()).id is not null as "بطولة الفرسان";
