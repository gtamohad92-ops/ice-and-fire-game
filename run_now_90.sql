-- إذن قراءة مقتطف المقالات
grant select (excerpt) on articles to anon, authenticated;
select 'تم' as "إذن المقتطف";
