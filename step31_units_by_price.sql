-- شغّل هذا الملف كاملاً مرة واحدة (ترتيب الوحدات من الأرخص إلى الأغلى)
update units u set sort = r.n from (
  select code, row_number() over (order by price_stars, sort) as n from units
) r where r.code = u.code;
select name_ar as "الوحدة", sort as "الترتيب" from units order by sort;
