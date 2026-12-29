-- لا يُنشر مقال بلا تسجيل كتابة: من ينشر من صفحة قديمة أو من خارج الموقع يُطلب منه تحديث الصفحة
create or replace function trg_articles_write_track() returns trigger language plpgsql security definer set search_path = public as $$
declare s write_sessions;
begin
  if exists (select 1 from profiles where id = new.author_id and is_admin) then return new; end if;
  select * into s from write_sessions where user_id = new.author_id;
  if not found then
    raise exception 'نسخة الموقع عندك قديمة. حدّث الصفحة ثم انشر مقالك (في الكمبيوتر Ctrl + Shift + R، وفي الهاتف أغلق التطبيق أو المتصفح وافتحه من جديد)';
  end if;
  new.write_tracked := true;
  new.write_chars := length(regexp_replace(coalesce(new.body, '') || coalesce(new.title, ''), '\s', '', 'g'));
  new.write_secs := greatest(0, extract(epoch from now() - s.started_at))::int;
  new.write_keys := s.keys; new.write_pastes := s.pastes;
  delete from write_sessions where user_id = new.author_id;
  return new;
end $$;

select 'تم' as "رفض المقالات غير المراقبة";
