-- رسالة عقوبة الذكاء الاصطناعي تصل في محادثة المايستر الأكبر مع اللاعب (تظهر عنده وعندك)
do $$
declare d text := pg_get_functiondef('public.admin_ai_article(bigint, text)'::regprocedure); n text;
begin
  n := regexp_replace(d, 'insert into gold_letters \(user_id, title, body\) values \(a\.author_id, [^;]*\);', 'perform maester_letter(a.author_id, t);');
  if n = d and position('maester_letter(a.author_id, t)' in d) = 0 then raise exception 'شغّل run_now_167 أولاً'; end if;
  if n <> d then execute n; end if;
end $$;
select 'تم' as "رسالة العقوبة";
