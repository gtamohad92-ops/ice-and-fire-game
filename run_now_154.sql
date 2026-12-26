-- قسم المواضيع العامة في المقالات
alter table articles drop constraint if exists articles_category_check;
alter table articles add constraint articles_category_check
  check (category in ('theories', 'houses', 'characters', 'chapters', 'castle', 'general'));
select 'تم' as "المواضيع العامة";
