-- إظهار إعدادات العائلات في لوحة الإعدادات
update game_settings set grp = 'families' where key in ('family_max', 'inactive_days', 'alliance_min');
update game_settings set label = 'أقصى عدد للاعبين النشطين في العائلة', min_v = 10, max_v = 200 where key = 'family_max';
update game_settings set label = 'أيام الغياب التي يُعدّ بعدها اللاعب خاملاً، فلا يُحسب في امتلاء العائلة والقلاع والتحالف', min_v = 3, max_v = 90 where key = 'inactive_days';
select key, value from game_settings where grp = 'families';
