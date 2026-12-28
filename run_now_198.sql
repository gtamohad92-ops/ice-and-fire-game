-- إشعارات الهاتف: الاشتراكات، وطابور الإشعارات، والأحداث التي تُرسل إشعاراً
create extension if not exists pg_net;

create table if not exists push_config (id int primary key default 1 check (id = 1), public_key text, set_at timestamptz);
alter table push_config enable row level security;
revoke all on push_config from anon, authenticated;

create table if not exists push_subs (
  endpoint text primary key, user_id uuid not null references profiles(id) on delete cascade,
  p256dh text not null, auth text not null, ua text, created_at timestamptz not null default now(), last_ok timestamptz);
create index if not exists push_subs_u on push_subs (user_id);
alter table push_subs enable row level security;
revoke all on push_subs from anon, authenticated;

-- user_id فارغ = لكل المشتركين (الإعلانات العامة)
create table if not exists push_queue (
  id bigserial primary key, user_id uuid references profiles(id) on delete cascade,
  title text not null, body text not null, open text, created_at timestamptz not null default now(), sent_at timestamptz, sent_n int);
create index if not exists push_queue_new on push_queue (id) where sent_at is null;
alter table push_queue enable row level security;
revoke all on push_queue from anon, authenticated;

-- المفتاح العام يقرؤه الجميع ليشتركوا
create or replace function push_public_key() returns text language sql stable security definer set search_path = public as $$
  select public_key from push_config where id = 1 $$;
grant execute on function push_public_key() to anon, authenticated;

create or replace function save_push_sub(p_endpoint text, p_p256dh text, p_auth text, p_ua text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'غير مسموح'; end if;
  if coalesce(p_endpoint, '') !~ '^https://' or length(p_endpoint) > 1000 then raise exception 'اشتراك غير صحيح'; end if;
  insert into push_subs (endpoint, user_id, p256dh, auth, ua) values (p_endpoint, auth.uid(), p_p256dh, p_auth, left(p_ua, 200))
  on conflict (endpoint) do update set user_id = auth.uid(), p256dh = excluded.p256dh, auth = excluded.auth, ua = excluded.ua;
end $$;
create or replace function drop_push_sub(p_endpoint text) returns void language sql security definer set search_path = public as $$
  delete from push_subs where endpoint = p_endpoint and user_id = auth.uid() $$;
grant execute on function save_push_sub(text, text, text, text), drop_push_sub(text) to authenticated;

-- تنبيه دالة الإرسال فور وصول إشعار جديد
create or replace function push_kick() returns void language plpgsql security definer set search_path = public as $$
begin
  perform net.http_post(url := 'https://tcuapzgefnybljgislrx.supabase.co/functions/v1/push',
    body := '{}'::jsonb, headers := '{"Content-Type":"application/json"}'::jsonb, timeout_milliseconds := 20000);
exception when others then null;
end $$;
revoke execute on function push_kick() from public, anon, authenticated;

create or replace function push_queue_kick() returns trigger language plpgsql security definer set search_path = public as $$
begin perform push_kick(); return null; end $$;
drop trigger if exists push_queue_kick on push_queue;
create trigger push_queue_kick after insert on push_queue for each statement execute function push_queue_kick();

create or replace function push_add(p_user uuid, p_title text, p_body text, p_open text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_user is not null and not exists (select 1 from push_subs where user_id = p_user) then return; end if;
  if p_user is null and not exists (select 1 from push_subs) then return; end if;
  insert into push_queue (user_id, title, body, open) values (p_user, left(p_title, 80), left(regexp_replace(p_body, '\s+', ' ', 'g'), 180), p_open);
exception when others then null;
end $$;
revoke execute on function push_add(uuid, text, text, text) from public, anon, authenticated;

create or replace function push_preview(p_body text) returns text language sql immutable as $$
  select case when p_body like '§%' then 'وصلتك رسالة جديدة، افتح اللعبة لقراءتها.' else p_body end $$;

-- دالة الإرسال تأخذ الإشعارات الجديدة مع اشتراكات أصحابها (لمفتاح الخادم فقط)
create or replace function push_take(p_limit int default 300) returns json language plpgsql security definer set search_path = public as $$
declare ids bigint[]; r json;
begin
  select array_agg(id) into ids from (select id from push_queue where sent_at is null order by id limit p_limit for update skip locked) x;
  if ids is null then return '[]'::json; end if;
  update push_queue set sent_at = now() where id = any(ids);
  select coalesce(json_agg(json_build_object('q', q.id, 'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
    'title', q.title, 'body', q.body, 'open', q.open)), '[]'::json) into r
  from push_queue q join push_subs s on q.user_id is null or s.user_id = q.user_id where q.id = any(ids);
  update push_queue q set sent_n = (select count(*) from push_subs s where q.user_id is null or s.user_id = q.user_id) where q.id = any(ids);
  return r;
end $$;
create or replace function push_done(p_ok text[], p_dead text[]) returns void language sql security definer set search_path = public as $$
  update push_subs set last_ok = now() where endpoint = any(p_ok);
  delete from push_subs where endpoint = any(p_dead) $$;
revoke execute on function push_take(int), push_done(text[], text[]) from public, anon, authenticated;
grant execute on function push_take(int), push_done(text[], text[]) to service_role;

-- الأحداث
create or replace function push_on_merc() returns trigger language plpgsql security definer set search_path = public as $$
declare j jsonb; g text; t text; b text;
begin
  begin j := substr(new.body, 7)::jsonb; exception when others then return new; end;
  g := coalesce(j ->> 'group', 'جماعة مرتزقة');
  if j ->> 'k' = 'warn' then t := 'جماعة مرتزقة تقترب';
    b := 'رصد كشّافوك ' || g || ' تتقدم نحو ' || coalesce('قلعة ' || (j ->> 'castle'), 'أراضيك') || '. استعد قبل وصولها.';
  else t := 'تقرير قائد الجيش';
    b := case j ->> 'k' when 'raid' then 'اجتاحت ' || g || ' دفاعاتك. افتح التقرير لتعرف خسائرك.'
      when 'repel' then 'صدّ جيشك ' || g || '. افتح التقرير لتعرف التفاصيل.'
      else 'انسحبت ' || g || ' قبل أن تبلغ أراضيك.' end;
  end if;
  perform push_add(new.user_id, t, b, 'army'); return new;
end $$;
drop trigger if exists push_merc on merc_letters;
create trigger push_merc after insert on merc_letters for each row execute function push_on_merc();

create or replace function push_on_threat() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'warn' then perform push_add(new.user_id, 'غزاة يقتربون', 'رصد قائد جيشك غزاة يقتربون من ' || coalesce(new.castle_name, 'أراضيك') || '.', 'army');
  else perform push_add(new.user_id, 'تقرير قائد الجيش', case when new.repelled then 'صدّ جيشك الغارة على ' else 'سقطت دفاعات ' end || coalesce(new.castle_name, 'قلعتك') || case when new.repelled then '.' else ' أمام الغزاة.' end, 'army');
  end if; return new;
end $$;
drop trigger if exists push_threat on threat_letters;
create trigger push_threat after insert on threat_letters for each row execute function push_on_threat();

create or replace function push_on_battle() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.defender_id is not null then
    perform push_add(new.defender_id, 'هجوم على جيشك', coalesce(new.attacker_name, 'لاعب') || ' هاجمك ' || case when new.attacker_won then 'وانتصر عليك.' else 'فصددته.' end || ' افتح التقرير لتعرف التفاصيل.', 'army');
  end if; return new;
end $$;
drop trigger if exists push_battle on battles;
create trigger push_battle after insert on battles for each row execute function push_on_battle();

create or replace function push_on_dm() returns trigger language plpgsql security definer set search_path = public as $$
declare mid uuid := maester_id();
begin
  if new.to_id is null or new.to_id = new.from_id then return new; end if;
  perform push_add(new.to_id, case when new.from_id = mid then 'رسالة من المايستر الأكبر' else coalesce((select username from profiles where id = new.from_id), 'رسالة جديدة') end,
    push_preview(new.body), case when new.from_id = mid then 'maester' else 'inbox' end);
  return new;
end $$;
drop trigger if exists push_dm on direct_messages;
create trigger push_dm after insert on direct_messages for each row execute function push_on_dm();

create or replace function push_on_broadcast() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform push_add(null, coalesce(nullif(new.title, ''), 'المايستر الأكبر'), push_preview(new.body), 'maester'); return new;
end $$;
drop trigger if exists push_broadcast on messages;
create trigger push_broadcast after insert on messages for each row execute function push_on_broadcast();

create or replace function push_on_letter() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform push_add(new.user_id, case tg_table_name when 'gold_letters' then 'قائد العباءات الذهبية' when 'tourney_letters' then 'قيّم المباريات' else 'المجلس الحربي' end,
    coalesce(nullif(new.title, ''), push_preview(new.body)), case tg_table_name when 'gold_letters' then 'gold' when 'tourney_letters' then 'tourney' else 'maester' end);
  return new;
end $$;
drop trigger if exists push_letter on gold_letters;
create trigger push_letter after insert on gold_letters for each row execute function push_on_letter();
drop trigger if exists push_letter on tourney_letters;
create trigger push_letter after insert on tourney_letters for each row execute function push_on_letter();
drop trigger if exists push_letter on kw_letters;
create trigger push_letter after insert on kw_letters for each row execute function push_on_letter();

-- لوحة المايستر
create or replace function admin_push_set_key(p_key text) returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if coalesce(p_key, '') !~ '^[A-Za-z0-9_-]{80,100}$' then raise exception 'مفتاح غير صحيح'; end if;
  insert into push_config (id, public_key, set_at) values (1, p_key, now()) on conflict (id) do update set public_key = p_key, set_at = now();
  delete from push_subs where true;
end $$;
create or replace function admin_push() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object('key', (select public_key from push_config where id = 1), 'set_at', (select set_at from push_config where id = 1),
    'players', (select count(distinct user_id) from push_subs), 'devices', (select count(*) from push_subs),
    'today', (select count(*) from push_queue where created_at > now() - interval '24 hours'),
    'stuck', (select count(*) from push_queue where sent_at is null and created_at < now() - interval '10 minutes'),
    'me', exists (select 1 from push_subs where user_id = auth.uid()),
    'list', (select coalesce(json_agg(json_build_object('user_id', p.id, 'username', p.username, 'family_code', p.family_code, 'n', x.n, 'at', x.at) order by x.at desc), '[]'::json)
      from (select user_id, count(*) n, max(created_at) at from push_subs group by user_id) x join profiles p on p.id = x.user_id),
    'log', (select coalesce(json_agg(json_build_object('title', title, 'body', body, 'all', user_id is null, 'username', (select username from profiles where id = q.user_id),
      'at', created_at, 'sent', sent_at is not null, 'n', sent_n) order by id desc), '[]'::json) from (select * from push_queue order by id desc limit 60) q));
end $$;
create or replace function admin_push_test() returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if not exists (select 1 from push_subs where user_id = auth.uid()) then raise exception 'فعّل الإشعارات على جهازك أولاً'; end if;
  insert into push_queue (user_id, title, body, open) values (auth.uid(), 'إشعار تجريبي', 'الإشعارات تعمل. هكذا تصل الرسائل إلى هواتف اللاعبين.', 'maester');
end $$;
grant execute on function admin_push_set_key(text), admin_push(), admin_push_test() to authenticated;

-- احتياط: كل 5 دقائق يُعاد تنبيه دالة الإرسال إن بقي شيء لم يُرسل
create or replace function push_retry() returns void language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from push_queue where sent_at is null) then perform push_kick(); end if;
  delete from push_queue where created_at < now() - interval '30 days';
end $$;
do $$ declare src text;
begin
  src := pg_get_functiondef('public.system_tick()'::regprocedure);
  if position('push_retry' in src) = 0 then
    src := regexp_replace(src, 'end\s*\$function\$\s*$', '  begin perform push_retry(); exception when others then insert into auto_event_errors (step, err) values (''push_retry'', sqlerrm); end;' || E'\n' || 'end $function$');
    execute src;
  end if;
end $$;

select 'تم' as "إشعارات الهاتف";
