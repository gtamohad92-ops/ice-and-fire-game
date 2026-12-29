-- مراقبة كتابة المقالات: مدة الكتابة تُسجَّل في قاعدة البيانات، وعدد الضغطات ومحاولات اللصق، وتنبيه للمايستر على المقال المشبوه
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('wr_max_wpm', 60, 'مراقبة الكتابة: أقصى سرعة طبيعية (كلمة في الدقيقة)، وما فوقها مشبوه', 'articles', 92, 10, 300),
  ('wr_min_keys', 30, 'مراقبة الكتابة: أقل نسبة ضغطات إلى عدد الحروف (٪)، وما دونها مشبوه', 'articles', 93, 1, 100)
on conflict (key) do nothing;

alter table articles add column if not exists write_tracked boolean not null default false;
alter table articles add column if not exists write_secs int;
alter table articles add column if not exists write_keys int;
alter table articles add column if not exists write_pastes int;
alter table articles add column if not exists write_chars int;

create table if not exists write_sessions (user_id uuid primary key references profiles(id) on delete cascade,
  started_at timestamptz not null default now(), keys int not null default 0, pastes int not null default 0, updated_at timestamptz);
alter table write_sessions enable row level security;
revoke all on write_sessions from anon, authenticated;

-- أول حرف يكتبه اللاعب يبدأ تسجيل المدة (لا يتغير بعدها حتى ينشر)
create or replace function write_begin() returns void language sql security definer set search_path = public as $$
  insert into write_sessions (user_id) values (auth.uid()) on conflict (user_id) do nothing $$;
create or replace function write_stats(p_keys int, p_pastes int) returns void language sql security definer set search_path = public as $$
  insert into write_sessions (user_id, keys, pastes, updated_at) values (auth.uid(), greatest(0, coalesce(p_keys, 0)), greatest(0, coalesce(p_pastes, 0)), now())
  on conflict (user_id) do update set keys = excluded.keys, pastes = excluded.pastes, updated_at = now() $$;
grant execute on function write_begin(), write_stats(int, int) to authenticated;

create or replace function trg_articles_write_track() returns trigger language plpgsql security definer set search_path = public as $$
declare s write_sessions;
begin
  if exists (select 1 from profiles where id = new.author_id and is_admin) then return new; end if;
  select * into s from write_sessions where user_id = new.author_id;
  new.write_tracked := true;
  new.write_chars := length(regexp_replace(coalesce(new.body, '') || coalesce(new.title, ''), '\s', '', 'g'));
  if found then
    new.write_secs := greatest(0, extract(epoch from now() - s.started_at))::int;
    new.write_keys := s.keys; new.write_pastes := s.pastes;
    delete from write_sessions where user_id = new.author_id;
  end if;
  return new;
end $$;
drop trigger if exists trg_articles_ab_write on articles;
create trigger trg_articles_ab_write before insert on articles for each row execute function trg_articles_write_track();

-- حكم المقال: مشبوه أم لا، والأسباب
create or replace function write_verdict(a articles) returns json language plpgsql stable security definer set search_path = public as $$
declare w int := coalesce(a.word_count, array_length(regexp_split_to_array(trim(coalesce(a.body, '')), '\s+'), 1), 0);
  r text[] := '{}'; wpm numeric; kp numeric;
begin
  if not a.write_tracked then return null; end if;
  if a.write_secs is null then r := r || 'لم تُسجَّل كتابته في الموقع'::text;
  else
    wpm := w / greatest(a.write_secs / 60.0, 0.1);
    if wpm > gs('wr_max_wpm') then r := r || ('كُتب بسرعة '::text || round(wpm)::text || ' كلمة في الدقيقة'); end if;
    kp := 100.0 * coalesce(a.write_keys, 0) / greatest(a.write_chars, 1);
    if kp < gs('wr_min_keys') then r := r || ('ضغطاته '::text || round(kp)::text || '٪ فقط من حروفه'); end if;
  end if;
  return json_build_object('secs', a.write_secs, 'keys', a.write_keys, 'pastes', coalesce(a.write_pastes, 0), 'chars', a.write_chars, 'words', w,
    'sus', array_length(r, 1) > 0, 'why', to_json(r));
end $$;
revoke execute on function write_verdict(articles) from public, anon, authenticated;

create or replace function admin_write_map() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_object_agg(id, write_verdict(a)), '{}'::json) from (select * from articles where write_tracked order by id desc limit 3000) a);
end $$;
grant execute on function admin_write_map() to authenticated;

select 'تم' as "مراقبة الكتابة";
