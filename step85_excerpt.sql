-- تخفيف استهلاك البيانات: قائمة المقالات تجلب مقتطفاً بدل النص الكامل
alter table articles add column if not exists excerpt text generated always as (left(body, 220)) stored;
select 'تم' as "مقتطف المقالات";
