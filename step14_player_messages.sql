-- الخطوة 14: رسائل بين اللاعبين بطريقة طلب الصداقة

create table if not exists contact_requests (
  id bigserial primary key,
  from_id uuid not null references profiles(id) on delete cascade,
  to_id uuid not null references profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted','declined')),
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  unique (from_id, to_id)
);
create table if not exists direct_messages (
  id bigserial primary key,
  from_id uuid not null references profiles(id) on delete cascade,
  to_id uuid not null references profiles(id) on delete cascade,
  body text not null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists dm_pair on direct_messages (least(from_id, to_id), greatest(from_id, to_id), created_at);

alter table contact_requests enable row level security;
alter table direct_messages enable row level security;
drop policy if exists "own requests" on contact_requests;
create policy "own requests" on contact_requests for select using (auth.uid() in (from_id, to_id));
drop policy if exists "own messages" on direct_messages;
create policy "own messages" on direct_messages for select using (auth.uid() in (from_id, to_id));
grant select on contact_requests, direct_messages to authenticated;

-- البحث عن لاعب لمراسلته
create or replace function search_players(p_q text) returns table(id uuid, username text, family text)
language sql security definer stable set search_path = public as $$
  select p.id, p.username, f.name_ar from profiles p left join families f on f.code = p.family_code
  where not p.is_admin and p.id <> auth.uid() and char_length(trim(p_q)) >= 2
    and (p.username ilike '%' || trim(p_q) || '%' or f.name_ar ilike '%' || trim(p_q) || '%')
  order by p.username limit 20
$$;
grant execute on function search_players(text) to authenticated;

-- حالة التواصل بين لاعبين: open / pending_out / pending_in / blocked / none
create or replace function contact_state(p_a uuid, p_b uuid) returns text
language sql security definer stable set search_path = public as $$
  select case
    when exists (select 1 from contact_requests where status = 'accepted'
                 and ((from_id = p_a and to_id = p_b) or (from_id = p_b and to_id = p_a))) then 'open'
    when exists (select 1 from contact_requests where status = 'declined' and from_id = p_a and to_id = p_b) then 'blocked'
    when exists (select 1 from contact_requests where status = 'pending' and from_id = p_a and to_id = p_b) then 'pending_out'
    when exists (select 1 from contact_requests where status = 'pending' and from_id = p_b and to_id = p_a) then 'pending_in'
    else 'none' end
$$;

-- إرسال رسالة: أول رسالة تصبح طلباً، وبعد القبول تصل مباشرة
create or replace function send_message(p_to uuid, p_body text) returns text
language plpgsql security definer set search_path = public as $$
declare st text; me profiles;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if p_to = auth.uid() then raise exception 'لا يمكنك مراسلة نفسك'; end if;
  if not exists (select 1 from profiles where id = p_to and not is_admin) then raise exception 'اللاعب غير موجود'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 1 or char_length(p_body) > 2000 then raise exception 'الرسالة من 1 إلى 2000 حرف'; end if;
  if (select count(*) from direct_messages where from_id = auth.uid() and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'أرسلت رسائل كثيرة، انتظر قليلاً';
  end if;

  st := contact_state(auth.uid(), p_to);
  if st = 'blocked' then raise exception 'لا يمكنك مراسلة هذا اللاعب'; end if;
  if st = 'pending_out' then raise exception 'طلبك ما زال بانتظار موافقة اللاعب'; end if;
  if st = 'pending_in' then raise exception 'هذا اللاعب أرسل لك طلباً، اقبله أولاً من صندوقك'; end if;
  if st = 'none' then
    insert into contact_requests (from_id, to_id) values (auth.uid(), p_to);
  end if;
  insert into direct_messages (from_id, to_id, body) values (auth.uid(), p_to, p_body);
  return case when st = 'open' then 'sent' else 'requested' end;
end $$;
grant execute on function send_message(uuid, text) to authenticated;

-- قبول أو رفض طلب
create or replace function respond_request(p_id bigint, p_accept boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  update contact_requests set status = case when p_accept then 'accepted' else 'declined' end, responded_at = now()
  where id = p_id and to_id = auth.uid() and status = 'pending';
  if not found then raise exception 'الطلب غير موجود'; end if;
end $$;
grant execute on function respond_request(bigint, boolean) to authenticated;

-- قائمة المحادثات المفتوحة مع آخر رسالة وعدد غير المقروء
create or replace function my_threads() returns table(other_id uuid, other_name text, last_body text, last_at timestamptz, unread int)
language sql security definer stable set search_path = public as $$
  with others as (
    select case when from_id = auth.uid() then to_id else from_id end as oid
    from contact_requests where status = 'accepted' and auth.uid() in (from_id, to_id)
  )
  select o.oid, p.username,
         (select body from direct_messages m where (m.from_id = o.oid and m.to_id = auth.uid()) or (m.from_id = auth.uid() and m.to_id = o.oid) order by created_at desc limit 1),
         (select max(created_at) from direct_messages m where (m.from_id = o.oid and m.to_id = auth.uid()) or (m.from_id = auth.uid() and m.to_id = o.oid)),
         (select count(*)::int from direct_messages m where m.from_id = o.oid and m.to_id = auth.uid() and m.read_at is null)
  from others o join profiles p on p.id = o.oid
  order by 4 desc nulls last
$$;
grant execute on function my_threads() to authenticated;

-- الطلبات الواردة مع أول رسالة
create or replace function my_requests() returns table(id bigint, from_id uuid, from_name text, family text, body text, created_at timestamptz)
language sql security definer stable set search_path = public as $$
  select r.id, r.from_id, p.username, f.name_ar,
         (select body from direct_messages m where m.from_id = r.from_id and m.to_id = auth.uid() order by created_at limit 1),
         r.created_at
  from contact_requests r join profiles p on p.id = r.from_id left join families f on f.code = p.family_code
  where r.to_id = auth.uid() and r.status = 'pending'
  order by r.created_at desc
$$;
grant execute on function my_requests() to authenticated;

create or replace function mark_thread_read(p_other uuid) returns void
language sql security definer set search_path = public as $$
  update direct_messages set read_at = now() where from_id = p_other and to_id = auth.uid() and read_at is null
$$;
grant execute on function mark_thread_read(uuid) to authenticated;

create or replace function thread_state(p_other uuid) returns text
language sql security definer stable set search_path = public as $$ select contact_state(auth.uid(), p_other) $$;
grant execute on function thread_state(uuid) to authenticated;
