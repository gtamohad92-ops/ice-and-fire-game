-- فحص تحالف فولانتيني تلي: لماذا لا تظهر له أدوات السيد
with me as (select id, username, family_code from profiles where username = 'فولانتيني تلي' limit 1)
select 'اللاعب موجود' as "البند", case when exists (select 1 from me) then 'نعم' else 'لا، الاسم غير مطابق' end as "النتيجة"
union all select 'سيد العائلة في النظام', coalesce((select p.username from profiles p, me where p.id = family_head_id(me.family_code)), 'لا أحد')
union all select 'هو السيد؟', (select case when family_head_id(me.family_code) = me.id then 'نعم' else 'لا' end from me)
union all select 'تحالف العائلة قائم؟', (select case when exists (select 1 from family_alliances fa where fa.family_code = me.family_code) then 'نعم' else 'لا' end from me)
union all select 'العائلة تملك مقرها؟', (select case when exists (select 1 from castles c where c.home_family = me.family_code and c.owner_family = me.family_code) then 'نعم' else 'لا' end from me)
union all select 'هو عضو في التحالف؟', (select case when exists (select 1 from alliance_members m where m.user_id = me.id) then 'نعم، في ' || (select m.family_code from alliance_members m where m.user_id = me.id) else 'لا' end from me)
union all select 'in_alliance يقول', (select case when in_alliance(me.id) then 'عضو' else 'ليس عضواً' end from me)
union all select 'إصلاح الانضمام التلقائي موجود؟', case when position('head_auto_join' in pg_get_functiondef('my_alliance()'::regprocedure)) > 0 then 'نعم' else 'لا' end;
