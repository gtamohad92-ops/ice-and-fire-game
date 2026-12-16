-- شغّل هذا الملف كاملاً مرة واحدة (الإطلاق التلقائي للأحداث)
-- الخطوة 32: الخزانة والتاجر وحرس الليل تنطلق تلقائياً في مواعيدها، ويبقى للمايستر إطلاقها مبكراً
-- المواعيد بتوقيت مسقط:
--   الخزانة 15%: يوم 1 من كل شهر لثلاثة أيام · الخزانة 20%: يوم 15 لمدة يومين
--   التاجر: كل جمعة لمدة يومين
--   حرس الليل: يوم 5 من يناير ومارس ومايو ويوليو وسبتمبر ونوفمبر، لسبعة أيام

create or replace function muscat_at(d date) returns timestamptz
language sql immutable as $$ select (d::timestamp) at time zone 'Asia/Muscat' $$;

create or replace function muscat_today() returns date
language sql stable as $$ select (now() at time zone 'Asia/Muscat')::date $$;

-- ===== المواعيد القادمة =====
create or replace function next_sale_slot(out slot date, out pct int, out days int, out starts timestamptz, out ends timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', muscat_today())::date; c record;
begin
  for c in
    select s, p, n from (values (m, 15, 3), (m + 14, 20, 2), ((m + interval '1 month')::date, 15, 3), ((m + interval '1 month')::date + 14, 20, 2)) v(s, p, n)
    order by s
  loop
    if muscat_at(c.s + c.n) > now() and not exists (select 1 from market_sales where market_sales.slot = c.s) then
      slot := c.s; pct := c.p; days := c.n; starts := muscat_at(c.s); ends := muscat_at(c.s + c.n); return;
    end if;
  end loop;
end $$;

create or replace function next_merchant_week(out week date, out starts timestamptz, out ends timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare d date := muscat_today(); dow int := extract(dow from muscat_today()); w date;
begin
  w := case when dow in (5, 6) then d - (dow - 5) else d + ((5 - dow + 7) % 7) end;
  while exists (select 1 from merchant_visits v where v.week = w) loop w := w + 7; end loop;
  week := w; starts := muscat_at(w); ends := muscat_at(w + 2);
end $$;

create or replace function next_watch_cycle(out month date, out starts timestamptz, out ends timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', muscat_today())::date;
begin
  if extract(month from m)::int % 2 = 0 then m := (m - interval '1 month')::date; end if;
  while muscat_at(m + 11) <= now() or exists (select 1 from watch_calls c where c.month = m) loop
    m := (m + interval '2 months')::date;
  end loop;
  month := m; starts := muscat_at(m + 4); ends := muscat_at(m + 11);
end $$;

-- ===== الإطلاق الفعلي (داخلي) =====
create or replace function do_launch_sale(p_slot date, p_pct int, p_days int, p_ends timestamptz, p_body text) returns boolean
language plpgsql security definer set search_path = public as $$
declare n int; word text := case when p_days = 2 then 'يومين' else 'ثلاثة أيام' end;
begin
  insert into market_sales (slot, percent, starts_at, ends_at) values (p_slot, p_pct, now(), p_ends) on conflict (slot) do nothing;
  get diagnostics n = row_count;
  if n = 0 then return false; end if;
  insert into messages (title, body, sender) values ('تخفيض الخزانة الملكية ' || p_pct || '%',
    coalesce(nullif(trim(p_body), ''),
      'إلى سادة الممالك السبع وسيداتها،' || chr(10) || chr(10) ||
      'تعلن الخزانة الملكية تخفيض أسعار الجنود في السوق بنسبة ' || p_pct || '%، ابتداءً من اليوم ولمدة ' || word || '. ويعود العمل بالأسعار المعتادة بانتهاء هذه المدة.' || chr(10) || chr(10) ||
      'الخزانة الملكية'), 'treasury');
  insert into news (body, kind) values ('الخزانة الملكية: تخفيض أسعار الجنود في السوق ' || p_pct || '%', 'maester');
  return true;
end $$;

create or replace function do_launch_merchant(p_week date, p_ends timestamptz) returns boolean
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into merchant_visits (week, ends_at) values (p_week, p_ends) on conflict (week) do nothing;
  get diagnostics n = row_count;
  if n = 0 then return false; end if;
  insert into messages (title, body, sender) values ('وصل التاجر اللايسيني', 'merchant', 'merchant');
  insert into news (body, kind) values ('رست سفينة التاجر اللايسيني على شواطئ الممالك السبع', 'maester');
  return true;
end $$;

create or replace function do_launch_watch(p_month date, p_ends timestamptz) returns boolean
language plpgsql security definer set search_path = public as $$
declare n int; players int;
begin
  if exists (select 1 from watch_calls where status = 'open') then return false; end if;
  select count(*) into players from profiles where not is_admin;
  insert into watch_calls (month, ends_at, goal) values (p_month, p_ends, greatest(300, players * 40)) on conflict (month) do nothing;
  get diagnostics n = row_count;
  if n = 0 then return false; end if;
  insert into messages (title, body, sender) values ('نداء حرس الليل',
    'إلى سادة الممالك السبع وسيداتها،' || chr(10) || chr(10) ||
    'الشتاء قادم، والجدار يحتاج رجالاً ومؤناً قبل أن يشتد البرد. نطلب منكم أن ترسلوا إلينا من جنودكم ومواردكم خلال سبعة أيام.' || chr(10) || chr(10) ||
    'فإن بلغت عطاياكم ما يحتاجه الجدار، صمد في وجه الشتاء، وكافأنا كل من أعان. وإن لم تبلغ، عبر الهمج جنوباً، ونال البرد من الممالك السبع جميعاً.' || chr(10) || chr(10) ||
    'القائد الأعلى لحرس الليل', 'watch');
  insert into news (body, kind) values ('نداء من الجدار: حرس الليل يطلب الرجال والمؤن قبل الشتاء', 'maester');
  return true;
end $$;

revoke execute on function do_launch_sale(date, int, int, timestamptz, text) from public, anon, authenticated;
revoke execute on function do_launch_merchant(date, timestamptz) from public, anon, authenticated;
revoke execute on function do_launch_watch(date, timestamptz) from public, anon, authenticated;

-- ===== التلقائي: يُستدعى عند فتح أي لاعب للعبة =====
create or replace function auto_events() returns void
language plpgsql security definer set search_path = public as $$
declare s record; m record; w record;
begin
  if auth.uid() is null then return; end if;
  perform resolve_watch_call();
  select * into s from next_sale_slot();
  if s.slot is not null and now() >= s.starts and not winter_active() then
    perform do_launch_sale(s.slot, s.pct, s.days, s.ends, null);
  end if;
  select * into m from next_merchant_week();
  if now() >= m.starts then perform do_launch_merchant(m.week, m.ends); end if;
  select * into w from next_watch_cycle();
  if now() >= w.starts then perform do_launch_watch(w.month, w.ends); end if;
end $$;
grant execute on function auto_events() to authenticated;

-- ===== المواعيد للوحة المايستر =====
create or replace function events_schedule() returns json
language plpgsql stable security definer set search_path = public as $$
declare s record; m record; w record;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into s from next_sale_slot();
  select * into m from next_merchant_week();
  select * into w from next_watch_cycle();
  return json_build_object(
    'sale', case when s.slot is null then null else json_build_object('slot', s.slot, 'pct', s.pct, 'days', s.days, 'starts', s.starts, 'ends', s.ends) end,
    'merchant', json_build_object('week', m.week, 'starts', m.starts, 'ends', m.ends),
    'watch', json_build_object('month', w.month, 'starts', w.starts, 'ends', w.ends));
end $$;
grant execute on function events_schedule() to authenticated;

-- ===== الإطلاق المبكر من المايستر =====
create or replace function launch_sale(p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare s record;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if winter_active() then raise exception 'سقط الجدار، ولا تخفيضات حتى ينتهي الشتاء'; end if;
  if exists (select 1 from market_sales where now() between starts_at and ends_at) then raise exception 'يوجد تخفيض جارٍ الآن'; end if;
  select * into s from next_sale_slot();
  if s.slot is null then raise exception 'لا يوجد تخفيض قادم'; end if;
  if char_length(trim(coalesce(p_body, ''))) < 10 then raise exception 'اكتب نص رسالة الخزانة'; end if;
  if not do_launch_sale(s.slot, s.pct, s.days, now() + make_interval(days => s.days), p_body) then raise exception 'أُطلق هذا التخفيض من قبل'; end if;
end $$;
grant execute on function launch_sale(text) to authenticated;

create or replace function launch_merchant() returns void
language plpgsql security definer set search_path = public as $$
declare m record;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if exists (select 1 from merchant_visits where now() between starts_at and ends_at) then raise exception 'التاجر في الميناء الآن'; end if;
  select * into m from next_merchant_week();
  if not do_launch_merchant(m.week, now() + interval '2 days') then raise exception 'أُطلق التاجر من قبل'; end if;
end $$;
grant execute on function launch_merchant() to authenticated;

create or replace function launch_watch_call() returns void
language plpgsql security definer set search_path = public as $$
declare w record;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  perform resolve_watch_call();
  if exists (select 1 from watch_calls where status = 'open') then raise exception 'نداء حرس الليل مفتوح الآن'; end if;
  select * into w from next_watch_cycle();
  if not do_launch_watch(w.month, now() + interval '7 days') then raise exception 'أُطلق هذا النداء من قبل'; end if;
end $$;
grant execute on function launch_watch_call() to authenticated;

select 'تم تجهيز الإطلاق التلقائي' as "النتيجة";
