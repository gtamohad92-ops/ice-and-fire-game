-- إظهار إعدادات تغيير العائلة في خانة العائلات
update game_settings set grp = 'families' where key in ('fchange_fee', 'fchange_inf_pct', 'fchange_days');
select 'تم' as "إعدادات تغيير العائلة";
