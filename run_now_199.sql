-- إلغاء إيقاف الحساب في عقوبة مقال الذكاء الاصطناعي، وتبقى العقوبة كما كانت قبله
update game_settings set value = 0 where key = 'ai_suspend_days';
select value as "أيام الإيقاف (0 = بلا إيقاف)" from game_settings where key = 'ai_suspend_days';
