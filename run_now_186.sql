-- سجل رواتب البلاط في خانة العرش والبلاط
do $$
declare d text := pg_get_functiondef('public.admin_court()'::regprocedure); n text;
begin
  if position('court_salary_log' in d) > 0 then return; end if;
  n := replace(d, '''log'', (select coalesce(json_agg(',
    '''salaries'', (select coalesce(json_agg(json_build_object(''day'', l.day, ''rank'', l.rank, ''name'', p.username, ''family_code'', p.family_code, ''stars'', l.stars, ''at'', l.at) order by l.day desc, l.rank), ''[]''::json)
             from court_salary_log l left join profiles p on p.id = l.user_id where l.day > muscat_today() - 14),
    ''pay'', json_build_object(''king'', gs(''king_salary''), ''hand'', gs(''hand_salary''), ''council'', gs(''council_salary'')),
    ''log'', (select coalesce(json_agg(');
  if n = d then raise exception 'لم يُعثر على موضع التعديل في admin_court'; end if;
  execute n;
end $$;
select 'تم' as "سجل الرواتب";
