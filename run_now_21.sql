-- شغّل هذا الملف كاملاً مرة واحدة (حذف آل بلاكمونت وقلعة بلاكمونت)
delete from auth.users where id in (select id from public.profiles where family_code = 'house_blackmont' and not is_admin);
delete from castles where home_family = 'house_blackmont' or owner_family = 'house_blackmont' or name_ar = 'بلاكمونت';
delete from families where code = 'house_blackmont';
select (select count(*) from families) as "عدد العائلات", (select count(*) from castles) as "عدد القلاع";
