-- لا يُنشر مقال إلا من الصفحة الحالية: الصفحة ترسل رقم نسختها، وقاعدة البيانات ترفض الصفحات الأقدم
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('write_min_v', 2, 'مراقبة الكتابة: أقل رقم نسخة للصفحة يُقبل منها نشر المقالات', 'articles', 94, 0, 100)
on conflict (key) do nothing;
alter table write_sessions add column if not exists client_v int not null default 0;

create or replace function write_stats(p_keys int, p_pastes int, p_v int) returns void language sql security definer set search_path = public as $$
  insert into write_sessions (user_id, keys, pastes, client_v, updated_at) values (auth.uid(), greatest(0, coalesce(p_keys, 0)), greatest(0, coalesce(p_pastes, 0)), coalesce(p_v, 0), now())
  on conflict (user_id) do update set keys = excluded.keys, pastes = excluded.pastes, client_v = excluded.client_v, updated_at = now() $$;
grant execute on function write_stats(int, int, int) to authenticated;
-- الصفحات القديمة تستدعي النسخة ذات المعاملين: تُسجَّل برقم 0 فتُرفض عند النشر
create or replace function write_stats(p_keys int, p_pastes int) returns void language sql security definer set search_path = public as $$
  select write_stats(p_keys, p_pastes, 0) $$;

create or replace function trg_articles_write_track() returns trigger language plpgsql security definer set search_path = public as $$
declare s write_sessions;
begin
  if exists (select 1 from profiles where id = new.author_id and is_admin) then return new; end if;
  select * into s from write_sessions where user_id = new.author_id;
  if not found or s.client_v < coalesce(gs('write_min_v'), 0) then
    raise exception 'نسخة الموقع عندك قديمة. حدّث الصفحة ثم انشر مقالك (في الكمبيوتر Ctrl + Shift + R، وفي الهاتف أغلق التطبيق أو المتصفح وافتحه من جديد)';
  end if;
  new.write_tracked := true;
  new.write_chars := length(regexp_replace(coalesce(new.body, '') || coalesce(new.title, ''), '\s', '', 'g'));
  new.write_secs := greatest(0, extract(epoch from now() - s.started_at))::int;
  new.write_keys := s.keys; new.write_pastes := s.pastes;
  delete from write_sessions where user_id = new.author_id;
  return new;
end $$;

select 'تم' as "قفل الصفحات القديمة";
