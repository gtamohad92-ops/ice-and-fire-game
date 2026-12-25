-- بيع الموارد للتاج: رسالة تأكيد تصل اللاعب في الخاص
do $$ declare src text;
begin
  src := pg_get_functiondef('estate_sell(text,integer)'::regprocedure);
  if position('maester_letter' in src) = 0 then
    src := replace(src, '  return pay;', '  perform maester_letter(me.id, ''تمّ بيعك للتاج: '' || est_res_ar(p_res, p_qty) || ''، وأُضيف ثمنها إلى خزينتك: '' || coalesce(tn_coins(pay), ''لا شيء'') || ''.'');' || E'\n' || '  return pay;');
    execute src;
  end if;
end $$;
select 'تم' as "رسالة البيع";
