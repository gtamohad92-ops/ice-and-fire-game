-- شغّل هذا الملف كاملاً مرة واحدة (تغيير اسم «حرس الملك» إلى «الحرس الشخصي»)
update units set name_ar = 'الحرس الشخصي' where code = 'kingsguard';
select code, name_ar from units where code = 'kingsguard';
