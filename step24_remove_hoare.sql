-- حذف عائلة آل هور وقلعتها أوركمونت نهائياً، مع حذف حسابات لاعبيها (بموافقة المايستر)
delete from auth.users where id in (select id from public.profiles where family_code = 'house_hoare' and not is_admin);

delete from castles where home_family = 'house_hoare' or owner_family = 'house_hoare' or name_ar = 'أوركمونت';
delete from families where code = 'house_hoare';

select (select count(*) from families) as "عدد العائلات", (select count(*) from castles) as "عدد القلاع";
