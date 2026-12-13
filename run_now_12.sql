-- شغّل هذا الملف مرة واحدة (قلعة الأصابع لآل بيليش)
insert into castles (name_ar, region, home_family, owner_family, sort)
values ('الأصابع', 'وادي آرن', 'house_baelish', 'house_baelish', 101)
on conflict (name_ar) do nothing;
