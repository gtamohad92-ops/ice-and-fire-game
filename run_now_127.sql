-- ===== فارس البطولات =====
create table if not exists tknight_levels (level int primary key, title text not null, power numeric not null, xp int not null, stars int not null, iron int not null, horses int not null);
insert into tknight_levels values
  (1, 'مرافق', 1, 0, 0, 0, 0),
  (2, 'فارس متجوّل', 1.5, 30, 98, 10, 0),
  (3, 'فارس مباريات', 2, 80, 196, 20, 2),
  (4, 'فارس مخضرم', 2.5, 160, 343, 30, 4),
  (5, 'فارس ذائع الصيت', 3, 280, 588, 40, 6),
  (6, 'بطل ساحة', 3.5, 450, 980, 60, 8),
  (7, 'أسطورة الممالك', 4, 700, 1715, 80, 12)
on conflict (level) do nothing;
alter table tknight_levels enable row level security;
create table if not exists tknights (user_id uuid primary key references profiles(id) on delete cascade, name text not null, level int not null default 1,
  xp int not null default 0, tourneys int not null default 0, wins int not null default 0, titles int not null default 0,
  created_at timestamptz not null default now(), renamed_at timestamptz);
alter table tknights enable row level security;
create table if not exists tknight_log (id bigserial primary key, user_id uuid references profiles(id) on delete cascade, kind text not null, body text not null, created_at timestamptz not null default now());
create index if not exists tkl_at on tknight_log (id desc);
alter table tknight_log enable row level security;

alter table tourney_entries alter column power type numeric;
alter table tourney_matches alter column pa type numeric, alter column pb type numeric;

insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('tk_price', 490, 'ثمن فارس البطولات (نجوم)', 'tourney', 20, 0, 1000000),
  ('tk_min_days', 3, 'أقل عمر للحساب لشراء الفارس (أيام)', 'tourney', 21, 0, 365),
  ('tk_min_articles', 3, 'أقل عدد مقالات منشورة لشراء الفارس', 'tourney', 22, 0, 1000),
  ('tk_rename', 49, 'رسوم تغيير اسم الفارس (نجوم)', 'tourney', 23, 0, 100000),
  ('tk_only', 1, 'البطولة لفرسان البطولات وحدهم (1 نعم، 0 لا)', 'tourney', 24, 0, 1),
  ('tk_xp_join', 10, 'خبرة المشاركة في البطولة', 'tourney', 25, 0, 1000),
  ('tk_xp_win', 15, 'خبرة كل مبارزة يفوز بها', 'tourney', 26, 0, 1000),
  ('tk_xp_semi', 30, 'خبرة بلوغ نصف النهائي', 'tourney', 27, 0, 1000),
  ('tk_xp_champ', 60, 'خبرة الفوز بالبطولة', 'tourney', 28, 0, 1000)
on conflict (key) do nothing;

create or replace function tknight_name_ok(p text) returns text language plpgsql stable security definer set search_path = public as $$
begin
  p := trim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g'));
  if char_length(p) < 2 or char_length(p) > 20 then raise exception 'اسم الفارس من حرفين إلى 20 حرفاً'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p)) > 0) then raise exception 'في الاسم كلمة غير مسموحة'; end if;
  return p;
end $$;

create or replace function tknight_info() returns json language plpgsql security definer set search_path = public as $$
declare me profiles; k tknights; n int; d numeric;
begin
  select * into me from profiles where id = auth.uid();
  if not found then return null; end if;
  select * into k from tknights where user_id = me.id;
  select count(*) into n from articles where author_id = me.id and status = 'approved';
  d := extract(epoch from now() - me.created_at) / 86400;
  return json_build_object('price', gs('tk_price'), 'rename', gs('tk_rename'), 'only', gs('tk_only') = 1,
    'min_days', gs('tk_min_days'), 'min_articles', gs('tk_min_articles'), 'days', floor(d), 'articles', n,
    'treasury', me.treasury_stars, 'res', (select row_to_json(r) from player_resources r where r.user_id = me.id),
    'xp_rules', json_build_object('join', gs('tk_xp_join'), 'win', gs('tk_xp_win'), 'semi', gs('tk_xp_semi'), 'champ', gs('tk_xp_champ')),
    'levels', (select json_agg(row_to_json(l) order by l.level) from tknight_levels l),
    'knight', case when k.user_id is null then null else json_build_object('name', k.name, 'level', k.level, 'xp', k.xp, 'tourneys', k.tourneys, 'wins', k.wins, 'titles', k.titles, 'since', k.created_at) end);
end $$;

create or replace function tknight_public(p_id uuid) returns json language sql stable security definer set search_path = public as $$
  select json_build_object('name', k.name, 'level', k.level, 'title', l.title, 'tourneys', k.tourneys, 'wins', k.wins, 'titles', k.titles)
  from tknights k join tknight_levels l on l.level = k.level where k.user_id = p_id $$;

create or replace function tknight_buy(p_name text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles; n int;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  if exists (select 1 from tknights where user_id = me.id) then raise exception 'لديك فارس بطولات'; end if;
  if now() - me.created_at < make_interval(days => gs('tk_min_days')::int) then raise exception 'يُشترى الفارس بعد % أيام من التسجيل', gs('tk_min_days')::int; end if;
  select count(*) into n from articles where author_id = me.id and status = 'approved';
  if n < gs('tk_min_articles') then raise exception 'يُشترى الفارس بعد نشر % مقالات', gs('tk_min_articles')::int; end if;
  if me.treasury_stars < gs('tk_price') then raise exception 'خزينتك لا تكفي لثمن الفارس'; end if;
  p_name := tknight_name_ok(p_name);
  update profiles set treasury_stars = treasury_stars - gs('tk_price')::bigint where id = me.id;
  insert into tknights (user_id, name) values (me.id, p_name);
  insert into tknight_log (user_id, kind, body) values (me.id, 'buy', 'اشترى فارس البطولات وسمّاه «' || p_name || '»');
end $$;

create or replace function tknight_rename(p_name text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles; k tknights;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid() for update;
  select * into k from tknights where user_id = me.id for update;
  if not found then raise exception 'لا تملك فارس بطولات'; end if;
  p_name := tknight_name_ok(p_name);
  if p_name = k.name then raise exception 'هذا اسم فارسك الآن'; end if;
  if me.treasury_stars < gs('tk_rename') then raise exception 'خزينتك لا تكفي لرسوم تغيير الاسم'; end if;
  update profiles set treasury_stars = treasury_stars - gs('tk_rename')::bigint where id = me.id;
  update tknights set name = p_name, renamed_at = now() where user_id = me.id;
  insert into tknight_log (user_id, kind, body) values (me.id, 'rename', 'غيّر اسم فارسه من «' || k.name || '» إلى «' || p_name || '»');
end $$;

create or replace function tknight_upgrade() returns void language plpgsql security definer set search_path = public as $$
declare me profiles; k tknights; nx tknight_levels; r player_resources;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid() for update;
  select * into k from tknights where user_id = me.id for update;
  if not found then raise exception 'لا تملك فارس بطولات'; end if;
  select * into nx from tknight_levels where level = k.level + 1;
  if not found then raise exception 'بلغ فارسك أعلى المراتب'; end if;
  if k.xp < nx.xp then raise exception 'خبرة فارسك لا تكفي بعد'; end if;
  select * into r from player_resources where user_id = me.id for update;
  if me.treasury_stars < nx.stars then raise exception 'خزينتك لا تكفي لتكلفة الترقية'; end if;
  if coalesce(r.iron, 0) < nx.iron then raise exception 'حديدك لا يكفي للترقية'; end if;
  if coalesce(r.horses, 0) < nx.horses then raise exception 'خيلك لا تكفي للترقية'; end if;
  update profiles set treasury_stars = treasury_stars - nx.stars where id = me.id;
  update player_resources set iron = iron - nx.iron, horses = horses - nx.horses where user_id = me.id;
  update tknights set level = nx.level where user_id = me.id;
  insert into tknight_log (user_id, kind, body) values (me.id, 'upgrade', 'رقّى فارسه «' || k.name || '» إلى مرتبة ' || nx.title || ' (المستوى ' || nx.level || ')');
  if nx.level = 7 then
    insert into news (body, kind) values ('بلغ ' || k.name || '، فارس ' || me.username || '، مرتبة أسطورة الممالك', 'maester');
  end if;
end $$;

create or replace function admin_tknights() returns json language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'list', (select coalesce(json_agg(json_build_object('user_id', k.user_id, 'username', p.username, 'family_code', p.family_code, 'name', k.name, 'level', k.level,
        'title', l.title, 'xp', k.xp, 'tourneys', k.tourneys, 'wins', k.wins, 'titles', k.titles, 'since', k.created_at, 'renamed_at', k.renamed_at) order by k.level desc, k.xp desc), '[]'::json)
      from tknights k join profiles p on p.id = k.user_id join tknight_levels l on l.level = k.level),
    'log', (select coalesce(json_agg(json_build_object('at', g.created_at, 'kind', g.kind, 'body', g.body, 'username', p.username, 'family_code', p.family_code, 'user_id', g.user_id) order by g.id desc), '[]'::json)
      from (select * from tknight_log order by id desc limit 300) g left join profiles p on p.id = g.user_id),
    'levels', (select json_agg(row_to_json(l) order by l.level) from tknight_levels l));
end $$;

create or replace function admin_tknight_rename(p_user uuid, p_name text) returns void language plpgsql security definer set search_path = public as $$
declare k tknights;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into k from tknights where user_id = p_user for update;
  if not found then raise exception 'لا فارس لهذا اللاعب'; end if;
  p_name := trim(p_name);
  if char_length(p_name) < 2 or char_length(p_name) > 20 then raise exception 'اسم الفارس من حرفين إلى 20 حرفاً'; end if;
  update tknights set name = p_name, renamed_at = now() where user_id = p_user;
  insert into tknight_log (user_id, kind, body) values (p_user, 'admin_rename', 'غيّر المايستر اسم فارسه من «' || k.name || '» إلى «' || p_name || '»');
  perform maester_letter(p_user, 'غيّر المايستر الأكبر اسم فارس بطولاتك من «' || k.name || '» إلى «' || p_name || '»، لمخالفة الاسم السابق قواعد اللعبة.');
end $$;

create or replace function tourney_run(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
declare t tourneys; n int; sz int := 1; r int := 1; ids uuid[]; nxt uuid[]; a uuid; b uuid; pa numeric; pb numeric; ra int; rb int; wa int; wb int;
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
  -- خبرة فرسان البطولات
  update tknights k set xp = k.xp + gs('tk_xp_join')::int
      + gs('tk_xp_win')::int * (select count(*) from tourney_matches m where m.tourney_id = t.id and m.winner = k.user_id and m.a is not null and m.b is not null)
      + case when te.place in (1, 2, 3) then gs('tk_xp_semi')::int else 0 end
      + case when te.place = 1 then gs('tk_xp_champ')::int else 0 end,
    tourneys = k.tourneys + 1,
    wins = k.wins + (select count(*) from tourney_matches m where m.tourney_id = t.id and m.winner = k.user_id and m.a is not null and m.b is not null),
    titles = k.titles + case when te.place = 1 then 1 else 0 end
  from tourney_entries te where te.tourney_id = t.id and te.user_id = k.user_id and te.unit = 'tknight';
  select username, gender into nm, g from profiles where id = w;
  select username into nm2 from profiles where id = fin_l;
  insert into news (body, kind) values (nm || case when g = 'f' then ' فازت' else ' فاز' end || ' ببطولة الفرسان' || coalesce('، وجاء ' || nm2 || ' في المركز الثاني', ''), 'maester');
end $$;

create or replace function tourney_join(p_unit text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles; t tourneys; pw numeric; k tknights;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  if gs('tourney_on') <> 1 then raise exception 'البطولات موقوفة الآن'; end if;
  t := tourney_current();
  if t.id is null or not t.reg_open or now() >= t.starts_at - make_interval(hours => gs('tourney_close_hours')::int) then raise exception 'التسجيل في البطولة مغلق'; end if;
  if exists (select 1 from tourney_entries where tourney_id = t.id and user_id = me.id) then raise exception 'أنت مسجل في هذه البطولة'; end if;
  if p_unit = 'tknight' then
    select * into k from tknights where user_id = me.id;
    if not found then raise exception 'لا تملك فارس بطولات. تجده في السوق'; end if;
    select power into pw from tknight_levels where level = k.level;
  else
    if gs('tk_only') = 1 then raise exception 'البطولة لفرسان البطولات وحدهم. تجد فارسك في السوق'; end if;
    pw := tourney_power(p_unit);
    if pw is null then raise exception 'اختر فارسك'; end if;
    if coalesce((select quantity from armies where user_id = me.id and unit = p_unit), 0) < 1 then raise exception 'لا تملك هذا الفارس في جيشك'; end if;
  end if;
  if me.treasury_stars < t.fee then raise exception 'خزينتك لا تكفي لرسوم الدخول'; end if;
  update profiles set treasury_stars = treasury_stars - t.fee where id = me.id;
  insert into tourney_entries (tourney_id, user_id, unit, power, paid) values (t.id, me.id, p_unit, pw, t.fee);
end $$;

create or replace function tourney_bracket(p_t bigint, p_full boolean) returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('round', m.round, 'slot', m.slot, 'a', m.a, 'b', m.b, 'an', pa.username, 'bn', pb.username, 'ak', ka.name, 'bk', kb.name,
    'winner', m.winner, 'sa', m.sa, 'sb', m.sb, 'pa', case when p_full then m.pa end, 'pb', case when p_full then m.pb end,
    'rolls', case when p_full then m.rolls end) order by m.round, m.slot), '[]'::json)
  from tourney_matches m left join profiles pa on pa.id = m.a left join profiles pb on pb.id = m.b
    left join tourney_entries ea on ea.tourney_id = m.tourney_id and ea.user_id = m.a left join tknights ka on ka.user_id = m.a and ea.unit = 'tknight'
    left join tourney_entries eb on eb.tourney_id = m.tourney_id and eb.user_id = m.b left join tknights kb on kb.user_id = m.b and eb.unit = 'tknight'
  where m.tourney_id = p_t $$;

create or replace function admin_chat_new() returns json
language plpgsql stable security definer set search_path = public as $$
declare base timestamptz; m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select seen_at into base from admin_seen where k = 'chat_base';
  base := coalesce(base, now());
  return json_build_object(
    'threads', (select coalesce(json_agg(json_build_object('a', x.a, 'b', x.b, 'n', x.n)), '[]'::json) from (
      select least(d.from_id, d.to_id) a, greatest(d.from_id, d.to_id) b, count(*) n
      from direct_messages d left join admin_seen s on s.k = 'dm:' || least(d.from_id, d.to_id) || ':' || greatest(d.from_id, d.to_id)
      where d.created_at > base and d.created_at > coalesce(s.seen_at, base) and (m is null or (d.from_id <> m and d.to_id <> m))
      group by 1, 2) x),
    'allies', (select coalesce(json_agg(json_build_object('family_code', y.f, 'n', y.n)), '[]'::json) from (
      select a.family_code f, count(*) n from alliance_messages a left join admin_seen s on s.k = 'ally:' || a.family_code
      where a.created_at > base and a.created_at > coalesce(s.seen_at, base) and a.user_id is not null
      group by 1) y),
    'tourney', (select count(*) from tourney_entries e where e.created_at > greatest(base, coalesce((select seen_at from admin_seen where k = 'tourney'), base))),
    'bank', (select count(*) from bank_deposits d, lateral (select greatest(base, coalesce((select seen_at from admin_seen where k = 'bank'), base)) t) z
      where d.created_at > z.t or (d.closed_at > z.t and d.status in ('claimed', 'withdrawn'))),
    'prison', (select count(*) from captures c, lateral (select greatest(base, coalesce((select seen_at from admin_seen where k = 'prison'), base)) t) z
      where c.created_at > z.t or (c.closed_at > z.t and c.status = 'ransomed')),
    'tknight', (select count(*) from tknight_log l where l.kind in ('buy', 'upgrade') and l.created_at > greatest(base, coalesce((select seen_at from admin_seen where k = 'tknight'), base))));
end $$;

create or replace function admin_chat_seen(p_kind text, p_a text, p_b text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_k text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_kind = 'dm' then v_k := 'dm:' || least(p_a::uuid, p_b::uuid) || ':' || greatest(p_a::uuid, p_b::uuid);
  elsif p_kind = 'ally' then v_k := 'ally:' || p_a;
  elsif p_kind in ('tourney', 'bank', 'prison', 'tknight') then v_k := p_kind;
  elsif p_kind = 'all' then
    insert into admin_seen (k, seen_at) values ('chat_base', now()) on conflict (k) do update set seen_at = now();
    delete from admin_seen where k like 'dm:%' or k like 'ally:%' or k in ('tourney', 'bank', 'prison', 'tknight');
    return;
  else raise exception 'غير معروف'; end if;
  insert into admin_seen (k, seen_at) values (v_k, now()) on conflict (k) do update set seen_at = now();
end $$;

grant execute on function tknight_info(), tknight_public(uuid), tknight_buy(text), tknight_rename(text), tknight_upgrade(), admin_tknights(), admin_tknight_rename(uuid, text) to authenticated;
select 'تم' as "فارس البطولات";
