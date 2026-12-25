-- الإقطاعيات: غابة ومزرعة ومنجم وإسطبل، يسمّيها اللاعب، تنتج كل يوم، ويبيع الفائض للتاج
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('est_on', 1, 'الإقطاعيات مفعّلة (1 نعم، 0 لا)', 'estates', 1, 0, 1),
  ('est_min_days', 3, 'تُشترى الإقطاعيات بعد كم يوم من التسجيل', 'estates', 2, 0, 60),
  ('est_rename', 49, 'ثمن تغيير اسم الإقطاعية (نجوم)', 'estates', 3, 0, 100000),
  ('est_cap_days', 2, 'المحصول يتراكم كم يوماً ثم يتوقف', 'estates', 4, 1, 14),
  ('sell_wood', 7, 'سعر بيع الخشب للتاج (نجوم)', 'estates', 10, 0, 10000),
  ('sell_grain', 7, 'سعر بيع الحبوب للتاج (نجوم)', 'estates', 11, 0, 10000),
  ('sell_iron', 14, 'سعر بيع الحديد للتاج (نجوم)', 'estates', 12, 0, 10000),
  ('sell_horses', 73, 'سعر بيع الحصان للتاج (نجوم)', 'estates', 13, 0, 100000),
  ('sell_cap_wood', 10, 'أقصى ما يُباع من الخشب في اليوم', 'estates', 14, 0, 1000),
  ('sell_cap_grain', 10, 'أقصى ما يُباع من الحبوب في اليوم', 'estates', 15, 0, 1000),
  ('sell_cap_iron', 5, 'أقصى ما يُباع من الحديد في اليوم', 'estates', 16, 0, 1000),
  ('sell_cap_horses', 1, 'أقصى ما يُباع من الخيول في اليوم', 'estates', 17, 0, 100)
on conflict (key) do nothing;

create table if not exists estate_types (kind text primary key, title text not null, res text not null, price bigint not null,
  r1 numeric not null, r2 numeric not null, r3 numeric not null, sort int not null);
insert into estate_types values
  ('wood', 'غابة', 'wood', 245, 2, 3, 5, 1),
  ('grain', 'مزرعة', 'grain', 245, 2, 3, 5, 2),
  ('iron', 'منجم', 'iron', 343, 1, 2, 3, 3),
  ('horses', 'إسطبل', 'horses', 735, 0.2, 0.25, 0.3334, 4)
on conflict (kind) do nothing;
alter table estate_types enable row level security;

create table if not exists estates (id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade, kind text not null references estate_types(kind),
  name text not null, level int not null default 1, acc numeric not null default 0, acc_at timestamptz not null default now(),
  created_at timestamptz not null default now(), unique (user_id, kind));
alter table estates enable row level security;
create table if not exists estate_log (id bigserial primary key, user_id uuid references profiles(id) on delete cascade, kind text not null,
  body text not null, stars bigint not null default 0, res text, qty int not null default 0, created_at timestamptz not null default now());
create index if not exists estate_log_t on estate_log (created_at desc);
create index if not exists estate_log_u on estate_log (user_id, kind, created_at desc);
alter table estate_log enable row level security;

create or replace function est_rate(t estate_types, lv int) returns numeric language sql immutable as $$
  select case lv when 1 then t.r1 when 2 then t.r2 else t.r3 end $$;
create or replace function est_cap(t estate_types, lv int) returns numeric language sql stable as $$
  select greatest(est_rate(t, lv) * gs('est_cap_days'), 1) $$;
create or replace function est_now(e estates) returns numeric language plpgsql stable set search_path = public as $$
declare t estate_types;
begin
  select * into t from estate_types where kind = e.kind;
  return least(est_cap(t, e.level), e.acc + est_rate(t, e.level) * extract(epoch from (now() - e.acc_at)) / 86400);
end $$;
create or replace function est_name_ok(p text) returns text language plpgsql stable security definer set search_path = public as $$
begin
  p := trim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g'));
  if char_length(p) < 3 or char_length(p) > 30 then raise exception 'اسم الإقطاعية من 3 إلى 30 حرفاً'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p)) > 0) then raise exception 'في الاسم كلمة غير مسموحة'; end if;
  return p;
end $$;
create or replace function est_res_ar(r text, n int) returns text language sql immutable as $$
  select n || ' ' || case r when 'wood' then 'خشب' when 'grain' then 'حبوب' when 'iron' then 'حديد' else case when n = 1 then 'حصان' else 'خيول' end end $$;

create or replace function estates_info() returns json language plpgsql stable security definer set search_path = public as $$
declare me profiles;
begin
  select * into me from profiles where id = auth.uid();
  if not found then return null; end if;
  return json_build_object('on', gs('est_on') = 1, 'treasury', me.treasury_stars, 'rename', gs('est_rename'),
    'ok', now() - me.created_at >= make_interval(days => gs('est_min_days')::int), 'min_days', gs('est_min_days'),
    'res', (select json_build_object('wood', coalesce(r.wood, 0), 'iron', coalesce(r.iron, 0), 'grain', coalesce(r.grain, 0), 'horses', coalesce(r.horses, 0)) from (select 1) x left join player_resources r on r.user_id = me.id),
    'types', (select json_agg(json_build_object('kind', t.kind, 'title', t.title, 'res', t.res, 'price', t.price, 'rates', json_build_array(t.r1, t.r2, t.r3),
       'up', json_build_array(t.price, t.price * 2),
       'mine', (select json_build_object('id', e.id, 'name', e.name, 'level', e.level, 'ready', floor(est_now(e))::int, 'acc', round(est_now(e), 3), 'cap', est_cap(t, e.level), 'rate', est_rate(t, e.level),
           'next_at', case when est_now(e) >= est_cap(t, e.level) then null else now() + make_interval(secs => ((floor(est_now(e)) + 1 - est_now(e)) / est_rate(t, e.level) * 86400)::double precision) end,
           'full', est_now(e) >= est_cap(t, e.level)) from estates e where e.user_id = me.id and e.kind = t.kind)) order by t.sort) from estate_types t),
    'sell', (select json_object_agg(r, json_build_object('price', gs('sell_' || r), 'cap', gs('sell_cap_' || r),
       'left', greatest(0, gs('sell_cap_' || r) - coalesce((select sum(qty) from estate_log l where l.user_id = me.id and l.kind = 'sell' and l.res = r and l.created_at > now() - interval '1 day'), 0))))
       from unnest(array['wood', 'grain', 'iron', 'horses']) r));
end $$;

create or replace function estate_buy(p_kind text, p_name text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles; t estate_types;
begin
  perform assert_open();
  if gs('est_on') <> 1 then raise exception 'الإقطاعيات متوقفة الآن'; end if;
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  select * into t from estate_types where kind = p_kind;
  if not found then raise exception 'نوع غير معروف'; end if;
  if now() - me.created_at < make_interval(days => gs('est_min_days')::int) then raise exception 'تُشترى الإقطاعيات بعد % أيام من التسجيل', gs('est_min_days')::int; end if;
  if exists (select 1 from estates where user_id = me.id and kind = p_kind) then raise exception 'تملك % بالفعل', t.title; end if;
  p_name := est_name_ok(p_name);
  if me.treasury_stars < t.price then raise exception 'خزينتك لا تكفي'; end if;
  update profiles set treasury_stars = treasury_stars - t.price where id = me.id;
  insert into estates (user_id, kind, name) values (me.id, p_kind, p_name);
  insert into estate_log (user_id, kind, body, stars) values (me.id, 'buy', 'اشترى ' || t.title || ' وسمّاها «' || p_name || '»', t.price);
end $$;

create or replace function estate_collect(p_kind text) returns json language plpgsql security definer set search_path = public as $$
declare e estates; t estate_types; a numeric; n int;
begin
  perform assert_open();
  select * into e from estates where user_id = auth.uid() and kind = p_kind for update;
  if not found then raise exception 'لا تملك هذه الإقطاعية'; end if;
  select * into t from estate_types where kind = p_kind;
  a := est_now(e); n := floor(a)::int;
  if n < 1 then raise exception 'لم ينضج المحصول بعد'; end if;
  update estates set acc = a - n, acc_at = now() where id = e.id;
  perform add_resources(e.user_id, case when t.res = 'wood' then n else 0 end, case when t.res = 'iron' then n else 0 end, case when t.res = 'grain' then n else 0 end, case when t.res = 'horses' then n else 0 end);
  insert into estate_log (user_id, kind, body, res, qty) values (e.user_id, 'collect', 'جمع ' || est_res_ar(t.res, n) || ' من «' || e.name || '»', t.res, n);
  return json_build_object('n', n, 'res', t.res);
end $$;

create or replace function estate_upgrade(p_kind text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles; e estates; t estate_types; cost bigint;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid() for update;
  select * into e from estates where user_id = me.id and kind = p_kind for update;
  if not found then raise exception 'لا تملك هذه الإقطاعية'; end if;
  if e.level >= 3 then raise exception 'بلغت الإقطاعية أعلى مستوى'; end if;
  select * into t from estate_types where kind = p_kind;
  cost := t.price * e.level;
  if me.treasury_stars < cost then raise exception 'خزينتك لا تكفي'; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  update estates set acc = est_now(e), acc_at = now(), level = level + 1 where id = e.id;
  insert into estate_log (user_id, kind, body, stars) values (me.id, 'upgrade', 'رقّى «' || e.name || '» إلى المستوى ' || (e.level + 1), cost);
end $$;

create or replace function estate_rename(p_kind text, p_name text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles; e estates;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid() for update;
  select * into e from estates where user_id = me.id and kind = p_kind for update;
  if not found then raise exception 'لا تملك هذه الإقطاعية'; end if;
  p_name := est_name_ok(p_name);
  if me.treasury_stars < gs('est_rename') then raise exception 'خزينتك لا تكفي'; end if;
  update profiles set treasury_stars = treasury_stars - gs('est_rename')::bigint where id = me.id;
  update estates set name = p_name where id = e.id;
  insert into estate_log (user_id, kind, body, stars) values (me.id, 'rename', 'غيّر اسم «' || e.name || '» إلى «' || p_name || '»', gs('est_rename')::bigint);
end $$;

create or replace function estate_sell(p_res text, p_qty int) returns bigint language plpgsql security definer set search_path = public as $$
declare me profiles; lft numeric; pay bigint;
begin
  perform assert_open();
  if p_res not in ('wood', 'grain', 'iron', 'horses') or coalesce(p_qty, 0) < 1 then raise exception 'كمية غير صحيحة'; end if;
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  lft := gs('sell_cap_' || p_res) - coalesce((select sum(qty) from estate_log where user_id = me.id and kind = 'sell' and res = p_res and created_at > now() - interval '1 day'), 0);
  if p_qty > lft then raise exception 'بقي لك اليوم أن تبيع %', est_res_ar(p_res, greatest(lft, 0)::int); end if;
  perform add_resources(me.id, case when p_res = 'wood' then -p_qty else 0 end, case when p_res = 'iron' then -p_qty else 0 end, case when p_res = 'grain' then -p_qty else 0 end, case when p_res = 'horses' then -p_qty else 0 end);
  pay := (p_qty * gs('sell_' || p_res))::bigint;
  update profiles set treasury_stars = treasury_stars + pay where id = me.id;
  insert into estate_log (user_id, kind, body, stars, res, qty) values (me.id, 'sell', 'باع ' || est_res_ar(p_res, p_qty) || ' للتاج', pay, p_res, p_qty);
  return pay;
end $$;

create or replace function admin_estates() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'count', (select count(*) from estates), 'owners', (select count(distinct user_id) from estates),
    'spent', (select coalesce(sum(stars), 0) from estate_log where kind in ('buy', 'upgrade', 'rename')),
    'paid', (select coalesce(sum(stars), 0) from estate_log where kind = 'sell'),
    'by', (select json_object_agg(kind, n) from (select kind, count(*) n from estates group by kind) z),
    'list', (select coalesce(json_agg(json_build_object('id', e.id, 'kind', e.kind, 'title', t.title, 'name', e.name, 'level', e.level, 'user_id', e.user_id, 'username', p.username, 'family_code', p.family_code,
        'last', (select max(created_at) from estate_log l where l.user_id = e.user_id and l.kind = 'collect' and l.body like '%«' || e.name || '»%'), 'created_at', e.created_at) order by e.created_at desc), '[]'::json)
      from estates e join estate_types t on t.kind = e.kind join profiles p on p.id = e.user_id),
    'log', (select coalesce(json_agg(json_build_object('at', l.created_at, 'kind', l.kind, 'body', l.body, 'stars', l.stars, 'username', p.username, 'user_id', l.user_id) order by l.id desc), '[]'::json)
      from (select * from estate_log order by id desc limit 300) l left join profiles p on p.id = l.user_id));
end $$;

create or replace function admin_estate_rename(p_id bigint, p_name text) returns void language plpgsql security definer set search_path = public as $$
declare e estates;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into e from estates where id = p_id for update;
  if not found then raise exception 'غير موجودة'; end if;
  p_name := est_name_ok(p_name);
  update estates set name = p_name where id = e.id;
  insert into estate_log (user_id, kind, body) values (e.user_id, 'admin_rename', 'المايستر الأكبر غيّر اسم «' || e.name || '» إلى «' || p_name || '»');
  perform maester_letter(e.user_id, 'غيّر المايستر الأكبر اسم إقطاعيتك «' || e.name || '» إلى «' || p_name || '»، لأن الاسم السابق لا يليق بممالك وستروس. ولك أن تختار اسماً آخر لائقاً من صفحة «إقطاعياتي».');
end $$;
grant execute on function estates_info(), estate_buy(text, text), estate_collect(text), estate_upgrade(text), estate_rename(text, text), estate_sell(text, int), admin_estates(), admin_estate_rename(bigint, text) to authenticated;

-- تنبيه المايستر بالشراء والتسمية والترقية
do $$ declare src text;
begin
  src := pg_get_functiondef('admin_chat_new'::regproc);
  if position('''estates''' in src) = 0 then
    src := replace(src, '''tknight'', (select count(*)', '''estates'', (select count(*) from estate_log l where l.kind in (''buy'', ''rename'', ''upgrade'') and l.created_at > greatest(base, coalesce((select seen_at from admin_seen where k = ''estates''), base))),' || E'\n    ' || '''tknight'', (select count(*)');
    execute src;
  end if;
  src := pg_get_functiondef('admin_chat_seen'::regproc);
  if position('''estates''' in src) = 0 then
    src := replace(src, '''prison'', ''tknight''', '''prison'', ''tknight'', ''estates''');
    execute src;
  end if;
end $$;
select 'تم' as "الإقطاعيات";
