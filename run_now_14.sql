-- شغّل هذا الملف كاملاً مرة واحدة (صلاحيات المايستر والرقابة)
-- الخطوة 20: صلاحيات المايستر القصوى + الرقابة على الرسائل

alter table profiles add column if not exists banned boolean not null default false;

-- ===== إدارة لاعب: الخزينة والنفوذ والجيش والإيقاف =====
create or replace function admin_update_player(p_id uuid, p_treasury_delta bigint, p_influence_delta bigint, p_army jsonb, p_banned boolean)
returns text language plpgsql security definer set search_path = public, extensions, auth as $$
declare t profiles; k text; v int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into t from public.profiles where id = p_id for update;
  if not found then raise exception 'اللاعب غير موجود'; end if;
  if t.is_admin then raise exception 'لا يمكن تعديل حساب المايستر'; end if;

  update public.profiles set treasury_stars = greatest(0, treasury_stars + coalesce(p_treasury_delta, 0)),
                             influence = greatest(0, influence + coalesce(p_influence_delta, 0))
  where id = p_id;

  if p_army is not null then
    for k, v in select key, greatest(0, (value)::int) from jsonb_each_text(p_army) loop
      if exists (select 1 from public.units where code = k) then
        insert into public.armies (user_id, unit, quantity) values (p_id, k, v)
        on conflict (user_id, unit) do update set quantity = excluded.quantity;
      end if;
    end loop;
  end if;

  if p_banned is not null and p_banned <> t.banned then
    update public.profiles set banned = p_banned where id = p_id;
    if p_banned then
      -- قفل الحساب: كلمة مرور عشوائية لا يعرفها أحد، وإنهاء جلساته، وترك قلعته
      update auth.users set encrypted_password = crypt(gen_random_uuid()::text, gen_salt('bf')) where id = p_id;
      begin delete from auth.sessions where user_id = p_id; exception when others then null; end;
      begin delete from auth.refresh_tokens where user_id = p_id::text; exception when others then null; end;
      update public.castles set holder_id = null where holder_id = p_id;
      return 'تم إيقاف الحساب';
    else
      return 'رُفع الإيقاف. أعطِ اللاعب كلمة مرور مؤقتة ليدخل';
    end if;
  end if;
  return 'تم الحفظ';
end $$;
grant execute on function admin_update_player(uuid, bigint, bigint, jsonb, boolean) to authenticated;

-- ===== إدارة قلعة: نقلها لعائلة أو إزالة سيدها =====
create or replace function admin_set_castle(p_castle int, p_family text, p_clear_holder boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_family is not null and not exists (select 1 from families where code = p_family) then raise exception 'العائلة غير موجودة'; end if;
  update castles set
    owner_family = coalesce(p_family, owner_family),
    holder_id = case when p_clear_holder or (p_family is not null and p_family <> owner_family) then null else holder_id end
  where id = p_castle;
end $$;
grant execute on function admin_set_castle(int, text, boolean) to authenticated;

-- ===== الكلمات الممنوعة في الرسائل =====
create table if not exists banned_words (word text primary key);
alter table banned_words enable row level security;
drop policy if exists "maester manages words" on banned_words;
create policy "maester manages words" on banned_words for select using (is_admin());
grant select on banned_words to authenticated;
insert into banned_words (word) values
  ('كلب'),('حمار'),('غبي'),('حقير'),('تافه'),('وسخ'),('قذر'),('خنزير'),('يلعن'),('منحط'),
  ('سافل'),('واطي'),('زبالة'),('حثالة'),('أحمق'),('احمق'),('اخرس'),('انقلع'),('حيوان'),('ساقط')
on conflict do nothing;

create or replace function admin_word(p_word text, p_add boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  p_word := lower(trim(p_word));
  if char_length(p_word) < 2 then raise exception 'الكلمة قصيرة جداً'; end if;
  if p_add then insert into banned_words values (p_word) on conflict do nothing;
  else delete from banned_words where word = p_word; end if;
end $$;
grant execute on function admin_word(text, boolean) to authenticated;

-- إرسال رسالة مع الرقابة
create or replace function send_message(p_to uuid, p_body text) returns text
language plpgsql security definer set search_path = public as $$
declare st text; me profiles;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  if p_to = auth.uid() then raise exception 'لا يمكنك مراسلة نفسك'; end if;
  if not exists (select 1 from profiles where id = p_to and not is_admin) then raise exception 'اللاعب غير موجود'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 1 or char_length(p_body) > 2000 then raise exception 'الرسالة من 1 إلى 2000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p_body)) > 0) then
    raise exception 'الرسالة تحتوي على ألفاظ غير لائقة، عدّلها ثم أرسلها';
  end if;
  if (select count(*) from direct_messages where from_id = auth.uid() and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'أرسلت رسائل كثيرة، انتظر قليلاً';
  end if;
  st := contact_state(auth.uid(), p_to);
  if st = 'blocked' then raise exception 'لا يمكنك مراسلة هذا اللاعب'; end if;
  if st = 'pending_out' then raise exception 'طلبك ما زال بانتظار موافقة اللاعب'; end if;
  if st = 'pending_in' then raise exception 'هذا اللاعب أرسل لك طلباً، اقبله أولاً من صندوقك'; end if;
  if st = 'none' then insert into contact_requests (from_id, to_id) values (auth.uid(), p_to); end if;
  insert into direct_messages (from_id, to_id, body) values (auth.uid(), p_to, p_body);
  return case when st = 'open' then 'sent' else 'requested' end;
end $$;

-- ===== الإبلاغ عن رسالة =====
create table if not exists message_reports (
  id bigserial primary key,
  message_id bigint references direct_messages(id) on delete cascade,
  reporter_id uuid references profiles(id) on delete cascade,
  resolved boolean not null default false,
  created_at timestamptz not null default now(),
  unique (message_id, reporter_id)
);
alter table message_reports enable row level security;

create or replace function report_message(p_msg bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from direct_messages where id = p_msg and to_id = auth.uid()) then raise exception 'لا يمكنك الإبلاغ عن هذه الرسالة'; end if;
  insert into message_reports (message_id, reporter_id) values (p_msg, auth.uid()) on conflict do nothing;
end $$;
grant execute on function report_message(bigint) to authenticated;

create or replace function admin_reports() returns table(id bigint, message_id bigint, body text, from_id uuid, from_name text, to_name text, sent_at timestamptz, reported_at timestamptz)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    select r.id, m.id, m.body, m.from_id, pf.username, pt.username, m.created_at, r.created_at
    from message_reports r join direct_messages m on m.id = r.message_id
    join profiles pf on pf.id = m.from_id join profiles pt on pt.id = m.to_id
    where not r.resolved order by r.created_at desc;
end $$;
grant execute on function admin_reports() to authenticated;

create or replace function admin_resolve_report(p_id bigint, p_delete_message boolean) returns void
language plpgsql security definer set search_path = public as $$
declare mid bigint;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select message_id into mid from message_reports where id = p_id;
  update message_reports set resolved = true where id = p_id;
  if p_delete_message and mid is not null then delete from direct_messages where id = mid; end if;
end $$;
grant execute on function admin_resolve_report(bigint, boolean) to authenticated;

-- ===== المايستر يطّلع على كل المحادثات ويحذف أي رسالة =====
create or replace function admin_threads() returns table(a uuid, a_name text, b uuid, b_name text, messages int, last_body text, last_at timestamptz)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    with pairs as (
      select least(from_id, to_id) x, greatest(from_id, to_id) y, count(*)::int n, max(created_at) at
      from direct_messages group by 1, 2)
    select p.x, pa.username, p.y, pb.username, p.n,
           (select body from direct_messages m where least(m.from_id,m.to_id) = p.x and greatest(m.from_id,m.to_id) = p.y order by created_at desc limit 1),
           p.at
    from pairs p join profiles pa on pa.id = p.x join profiles pb on pb.id = p.y
    order by p.at desc limit 300;
end $$;
grant execute on function admin_threads() to authenticated;

create or replace function admin_thread(p_a uuid, p_b uuid) returns table(id bigint, from_id uuid, body text, created_at timestamptz)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select m.id, m.from_id, m.body, m.created_at from direct_messages m
    where (m.from_id = p_a and m.to_id = p_b) or (m.from_id = p_b and m.to_id = p_a) order by m.created_at;
end $$;
grant execute on function admin_thread(uuid, uuid) to authenticated;

create or replace function admin_delete_message(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  delete from direct_messages where id = p_id;
end $$;
grant execute on function admin_delete_message(bigint) to authenticated;

-- حالة الإيقاف تظهر في قائمة اللاعبين للمايستر
drop function if exists admin_players();
create or replace function admin_players() returns table(
  id uuid, username text, gender text, family text, region text, login_code text,
  articles int, influence bigint, treasury_stars bigint, created_at timestamptz, banned boolean)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    select p.id, p.username, p.gender, f.name_ar, f.region, p.login_code,
           (select count(*)::int from articles a where a.author_id = p.id and a.status = 'approved'),
           p.influence, p.treasury_stars, p.created_at, p.banned
    from profiles p left join families f on f.code = p.family_code
    where not p.is_admin
    order by p.created_at desc;
end $$;
grant execute on function admin_players() to authenticated;
