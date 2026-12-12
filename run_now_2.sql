-- شغّل هذا الملف كاملاً مرة واحدة (يشمل الخطوتين 5 و6)
-- الخطوة 5: رسائل المايستر الأكبر الجماعية + ترتيب الكتّاب

-- الرسائل الجماعية
create table if not exists messages (
  id bigserial primary key,
  title text not null,
  body text not null,
  created_at timestamptz not null default now()
);
create table if not exists message_reads (
  message_id bigint references messages(id) on delete cascade,
  user_id uuid references profiles(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (message_id, user_id)
);
alter table messages enable row level security;
alter table message_reads enable row level security;

drop policy if exists "players read messages" on messages;
create policy "players read messages" on messages for select using (auth.uid() is not null);
drop policy if exists "own reads" on message_reads;
create policy "own reads" on message_reads for select using (user_id = auth.uid());
drop policy if exists "mark own read" on message_reads;
create policy "mark own read" on message_reads for insert with check (user_id = auth.uid());

grant select on messages to authenticated;
grant select, insert on message_reads to authenticated;

-- إرسال رسالة جماعية (المايستر فقط)
create or replace function send_broadcast(p_title text, p_body text) returns bigint
language plpgsql security definer set search_path = public as $$
declare new_id bigint;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  p_title := trim(p_title); p_body := trim(p_body);
  if char_length(p_title) < 2 or char_length(p_title) > 150 then raise exception 'العنوان من 2 إلى 150 حرفاً'; end if;
  if char_length(p_body) < 2 or char_length(p_body) > 10000 then raise exception 'نص الرسالة قصير أو طويل جداً'; end if;
  insert into messages (title, body) values (p_title, p_body) returning id into new_id;
  return new_id;
end $$;

-- حذف رسالة (المايستر فقط)
create or replace function delete_broadcast(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  delete from messages where id = p_id;
end $$;

grant execute on function send_broadcast(text, text), delete_broadcast(bigint) to authenticated;

-- ترتيب اللاعبين حسب مجموع الكلمات في مقالاتهم المنشورة (للمايستر فقط)
create or replace function writers_leaderboard() returns table(
  rank int, username text, family text, login_code text, articles int, words bigint)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    select (row_number() over (order by coalesce(sum(a.word_count), 0) desc, count(a.id) desc, p.created_at))::int,
           p.username, f.name_ar, p.login_code, count(a.id)::int, coalesce(sum(a.word_count), 0)::bigint
    from profiles p
    left join families f on f.code = p.family_code
    left join articles a on a.author_id = p.id and a.status = 'approved'
    where not p.is_admin
    group by p.id, p.username, f.name_ar, p.login_code, p.created_at
    order by 1
    limit 100;
end $$;
grant execute on function writers_leaderboard() to authenticated;

-- الخطوة 6: إخفاء رمزيات الدخول عن اللاعبين + ترتيب الكتّاب للجميع

-- اللاعبون يرون بيانات بعضهم بدون رمزية الدخول ورقم العضوية
revoke select on profiles from anon, authenticated;
grant select (id, username, first_name, family_code, treasury_stars, is_admin, created_at)
  on profiles to anon, authenticated;

-- اللاعب يقرأ ملفه كاملاً (مع رمزيته) عبر هذه الدالة فقط
create or replace function my_profile() returns json
language sql security definer stable set search_path = public as $$
  select row_to_json(p) from profiles p where p.id = auth.uid()
$$;
grant execute on function my_profile() to authenticated;

-- ترتيب الكتّاب: يراه الجميع، والرمزيات تظهر للمايستر فقط
drop function if exists writers_leaderboard();
create or replace function writers_leaderboard() returns table(
  rank int, username text, family text, login_code text, articles int, words bigint)
language sql security definer stable set search_path = public as $$
  select (row_number() over (order by coalesce(sum(a.word_count), 0) desc, count(a.id) desc, p.created_at))::int,
         p.username, f.name_ar,
         case when is_admin() then p.login_code else null end,
         count(a.id)::int, coalesce(sum(a.word_count), 0)::bigint
  from profiles p
  left join families f on f.code = p.family_code
  left join articles a on a.author_id = p.id and a.status = 'approved'
  where not p.is_admin
  group by p.id, p.username, f.name_ar, p.login_code, p.created_at
  order by 1
  limit 100
$$;
grant execute on function writers_leaderboard() to anon, authenticated;
