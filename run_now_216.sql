-- الهجوم على اللاعبين: حذف شرط الـ24 ساعة القديم الثابت، فتبقى مدة «الساعات قبل أن يهاجم اللاعب الشخص نفسه مرة أخرى» في الإعدادات هي وحدها المعتمدة
do $$ declare src text; nsrc text;
begin
  src := pg_get_functiondef('public.attack_player(uuid)'::regprocedure);
  nsrc := regexp_replace(src, '\n\s*if exists \(select 1 from battles where attacker_id = me\.id and defender_id = tgt\.id and created_at > now\(\) - interval ''1 day''\) then\s*\n\s*raise exception ''هاجمت هذا اللاعب خلال آخر 24 ساعة'';\s*\n\s*end if;', '', 's');
  if position('خلال آخر 24 ساعة' in nsrc) > 0 then raise exception 'لم أجد الشرط القديم في دالة الهجوم'; end if;
  if nsrc <> src then execute nsrc; end if;
end $$;
select case when position('خلال آخر 24 ساعة' in pg_get_functiondef('public.attack_player(uuid)'::regprocedure)) = 0 then 'تم' else 'لا' end as "مدة مهاجمة اللاعب نفسه";
