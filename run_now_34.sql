-- ===== بداية نظيفة قبل الإطلاق =====
-- 1) حذف كل الحسابات ما عدا المايستر الأكبر (يحذف معها مقالاتهم وجيوشهم ورسائلهم ومواردهم...)
delete from auth.users u
where not exists (select 1 from public.profiles p where p.id = u.id and p.is_admin);

-- 2) إعادة القلاع لعائلاتها الأصلية
update castles set owner_family = home_family, holder_id = null, captured_at = null;

-- 3) إنهاء الأحداث الجارية الآن (بدون إعادة إطلاقها في نفس الدورة)
update market_sales    set ends_at = least(ends_at, now()) ;
update merchant_visits set ends_at = least(ends_at, now()) ;
delete from watch_calls;   -- النداء القادم تلقائياً: 5 من القمر الأول
delete from merchant_buys;
-- إن كانت دورة جارية لم تُسجَّل بعد، نسجّلها منتهية حتى لا تنطلق الآن
insert into merchant_visits (week, starts_at, ends_at)
  select week, now(), now() from next_merchant_week() where starts <= now() on conflict (week) do nothing;
insert into market_sales (slot, percent, starts_at, ends_at)
  select slot, pct, now(), now() from next_sale_slot() where starts <= now() on conflict (slot) do nothing;

-- 4) مسح الرسائل والأخبار والتنبيهات والتهديدات والمراسيم القديمة
delete from message_reads;
delete from messages;
delete from news;
delete from admin_alerts;
delete from threat_letters;
delete from threats;
delete from decree_votes;
delete from royal_decrees;
delete from battle_reads;
delete from battles;
delete from spy_missions;

-- 5) أول تهديد لكل منطقة بعد 11–17 يوماً من الآن
update threat_schedule set next_at = now() + interval '11 days' + random() * interval '6 days';

select (select count(*) from profiles) as "الحسابات المتبقية",
       (select username from profiles where is_admin limit 1) as "المايستر";
