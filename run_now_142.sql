-- 1) محادثة المايستر كانت تعرض أقدم 300 رسالة فقط، فلا تظهر الرسائل الجديدة لمن كثرت رسائله. الآن تعرض الأحدث
do $$ declare f text; src text; nsrc text;
begin
  foreach f in array array['my_maester_mail()', 'admin_mail_thread(uuid)'] loop
    src := pg_get_functiondef(f::regprocedure);
    nsrc := regexp_replace(src, 'return query (select .*?) order by d\.created_at limit (\d+);',
      'return query select * from (\1 order by d.created_at desc limit \2) z order by z.created_at;', 's');
    if nsrc <> src then execute nsrc; end if;
  end loop;
end $$;

-- 2) رسالة بيع الموارد تصل كبطاقة واضحة
do $$ declare src text;
begin
  src := pg_get_functiondef('estate_sell(text,integer)'::regprocedure);
  src := regexp_replace(src, '\n\s*perform maester_letter\(me\.id, ''تمّ بيعك.*?\);', '', 's');
  if position('§sale:' in src) = 0 then
    src := replace(src, '  return pay;', '  perform maester_letter(me.id, ''§sale:'' || json_build_object(''res'', p_res, ''qty'', p_qty, ''stars'', pay, ''treasury'', (select treasury_stars from profiles where id = me.id))::text);' || E'\n' || '  return pay;');
  end if;
  execute src;
end $$;
select 'تم' as "محادثة المايستر وبيع الموارد";
