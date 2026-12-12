-- شغّل هذا الملف كاملاً مرة واحدة (يشمل الخطوات 5 و6 و7 و8)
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

-- الخطوة 7: تنبيه للمايستر عند انضمام لاعب جديد

create table if not exists admin_alerts (
  id bigserial primary key,
  player_id uuid references profiles(id) on delete set null,
  player_name text not null,
  family text,
  region text,
  login_code text,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);
alter table admin_alerts enable row level security;
drop policy if exists "maester reads alerts" on admin_alerts;
create policy "maester reads alerts" on admin_alerts for select using (is_admin());
grant select on admin_alerts to authenticated;

create or replace function alert_new_player() returns trigger
language plpgsql security definer set search_path = public as $$
declare fam families;
begin
  if new.is_admin then return new; end if;
  select * into fam from families where code = new.family_code;
  insert into admin_alerts (player_id, player_name, family, region, login_code)
  values (new.id, new.username, fam.name_ar, fam.region, new.login_code);
  return new;
end $$;

drop trigger if exists trg_alert_new_player on profiles;
create trigger trg_alert_new_player after insert on profiles
for each row execute function alert_new_player();

create or replace function mark_alerts_read() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update admin_alerts set is_read = true where not is_read;
end $$;
grant execute on function mark_alerts_read() to authenticated;

-- الخطوة 8: قائمة كل اللاعبين للمايستر مع إمكانية الحذف

create or replace function admin_players() returns table(
  id uuid, username text, family text, region text, login_code text,
  articles int, words bigint, treasury_stars bigint, created_at timestamptz)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    select p.id, p.username, f.name_ar, f.region, p.login_code,
           count(a.id)::int, coalesce(sum(a.word_count), 0)::bigint, p.treasury_stars, p.created_at
    from profiles p
    left join families f on f.code = p.family_code
    left join articles a on a.author_id = p.id and a.status = 'approved'
    where not p.is_admin
    group by p.id, f.name_ar, f.region
    order by p.created_at desc;
end $$;
grant execute on function admin_players() to authenticated;

-- حذف لاعب نهائياً (حسابه ومقالاته وجيشه وإعجاباته)
create or replace function delete_player(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if exists (select 1 from public.profiles where id = p_id and is_admin) then raise exception 'لا يمكن حذف المايستر'; end if;
  delete from auth.users where id = p_id;
end $$;
grant execute on function delete_player(uuid) to authenticated;
