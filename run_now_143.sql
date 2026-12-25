-- تصحيح اسم مقر آل سيلتجار: جزيرة المخالب
update castles set name_ar = 'جزيرة المخالب' where name_ar = 'جزيرة الخالب';
select name_ar as "الاسم الآن", (select name_ar from families where code = home_family) as "العائلة" from castles where home_family = 'house_celtigar';
