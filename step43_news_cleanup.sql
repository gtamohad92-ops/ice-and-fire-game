-- ===== المغدفة: حذف الأخبار الأقدم من 7 أيام تلقائياً =====
create or replace function news_cleanup() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from news where created_at < now() - interval '7 days';
  return null;
end $$;
drop trigger if exists news_cleanup on news;
create trigger news_cleanup after insert on news for each statement execute function news_cleanup();
revoke all on function news_cleanup() from public, anon, authenticated;
delete from news where created_at < now() - interval '7 days';
select 'تم' as "تنظيف المغدفة";
