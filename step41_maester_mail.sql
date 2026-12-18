-- ===== رسائل اللاعبين إلى المايستر الأكبر =====
create or replace function maester_id() returns uuid
language sql stable security definer set search_path = public as $$ select id from profiles where is_admin order by created_at limit 1 $$;

-- اللاعب يرسل إلى المايستر (مسموح حتى للموقوف، ليتظلّم)
create or replace function send_to_maester(p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if auth.uid() is null or is_admin() then raise exception 'غير مسموح'; end if;
  if m is null then raise exception 'المايستر الأكبر غير موجود'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 2 or char_length(p_body) > 2000 then raise exception 'الرسالة من 2 إلى 2000 حرف'; end if;
  if (select count(*) from direct_messages where from_id = auth.uid() and to_id = m and created_at > now() - interval '1 day') >= 10 then
    raise exception 'أرسلت إلى المايستر الأكبر 10 رسائل اليوم، انتظر إلى الغد';
  end if;
  insert into direct_messages (from_id, to_id, body) values (auth.uid(), m, p_body);
end $$;

-- محادثة اللاعب مع المايستر (وتُعلَّم ردود المايستر مقروءة)
create or replace function my_maester_mail() returns table(id bigint, mine boolean, body text, created_at timestamptz)
language plpgsql security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  update direct_messages d set read_at = now() where d.from_id = m and d.to_id = auth.uid() and d.read_at is null;
  return query select d.id, d.from_id = auth.uid(), d.body, d.created_at from direct_messages d
    where (d.from_id = auth.uid() and d.to_id = m) or (d.from_id = m and d.to_id = auth.uid()) order by d.created_at limit 300;
end $$;

create or replace function maester_mail_unread() returns int
language sql stable security definer set search_path = public as $$
  select count(*)::int from direct_messages where from_id = maester_id() and to_id = auth.uid() and read_at is null $$;

create or replace function my_maester_mail_last() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('mine', d.from_id = auth.uid(), 'body', left(d.body, 120), 'created_at', d.created_at) from direct_messages d
  where (d.from_id = auth.uid() and d.to_id = maester_id()) or (d.from_id = maester_id() and d.to_id = auth.uid())
  order by d.created_at desc limit 1 $$;

-- صندوق المايستر
create or replace function admin_mail_threads() returns table(player uuid, name text, family_code text, last_body text, last_at timestamptz, unread int, total int)
language plpgsql stable security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    with t as (select case when d.from_id = m then d.to_id else d.from_id end p, d.* from direct_messages d where m in (d.from_id, d.to_id))
    select p.id, p.username, p.family_code,
      (select t2.body from t t2 where t2.p = p.id order by t2.created_at desc limit 1),
      max(t.created_at), count(*) filter (where t.to_id = m and t.read_at is null)::int, count(*)::int
    from t join profiles p on p.id = t.p group by p.id, p.username, p.family_code order by 5 desc;
end $$;

create or replace function admin_mail_thread(p_player uuid) returns table(id bigint, mine boolean, body text, created_at timestamptz)
language plpgsql security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update direct_messages d set read_at = now() where d.from_id = p_player and d.to_id = m and d.read_at is null;
  return query select d.id, d.from_id = m, d.body, d.created_at from direct_messages d
    where (d.from_id = p_player and d.to_id = m) or (d.from_id = m and d.to_id = p_player) order by d.created_at limit 500;
end $$;

create or replace function admin_mail_reply(p_player uuid, p_body text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if not exists (select 1 from profiles where id = p_player and not is_admin) then raise exception 'اللاعب غير موجود'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 1 or char_length(p_body) > 4000 then raise exception 'الرسالة من 1 إلى 4000 حرف'; end if;
  insert into direct_messages (from_id, to_id, body) values (maester_id(), p_player, p_body);
end $$;

-- محادثات المايستر لا تظهر في رقابة محادثات اللاعبين
create or replace function admin_threads() returns table(a uuid, a_name text, b uuid, b_name text, messages int, last_body text, last_at timestamptz)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    with pairs as (
      select least(from_id, to_id) x, greatest(from_id, to_id) y, count(*)::int n, max(created_at) at
      from direct_messages where maester_id() not in (from_id, to_id) group by 1, 2)
    select p.x, pa.username, p.y, pb.username, p.n,
           (select body from direct_messages m where least(m.from_id,m.to_id) = p.x and greatest(m.from_id,m.to_id) = p.y order by created_at desc limit 1),
           p.at
    from pairs p join profiles pa on pa.id = p.x join profiles pb on pb.id = p.y
    order by p.at desc limit 300;
end $$;

revoke all on function maester_id() from public, anon;
grant execute on function send_to_maester(text), my_maester_mail(), my_maester_mail_last(), maester_mail_unread(),
  admin_mail_threads(), admin_mail_thread(uuid), admin_mail_reply(uuid, text), admin_threads() to authenticated;
