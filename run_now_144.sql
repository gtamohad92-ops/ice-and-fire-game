-- فحص خزينة لاعب: اكتب اسمه في السطر التالي بين علامتي التنصيص ثم شغّل الملف
create temp table _who as select id, username, treasury_stars, created_at from profiles where username = 'اكتب الاسم هنا' limit 1;
create temp table _r (at timestamptz, src text, info text);
do $$ declare u uuid; r record; c text; q text;
begin
  select id into u from _who;
  if u is null then insert into _r values (now(), 'تنبيه', 'لم أجد لاعباً بهذا الاسم، تأكد من كتابته كما يظهر في اللعبة'); return; end if;
  for r in select table_name::text t from information_schema.columns where table_schema = 'public' and column_name = 'created_at'
           and table_name in ('market_sales','merchant_buys','estate_log','battles','resource_gifts','bank_deposits','tknight_log','activity_log','tourney_entries','captures','watch_gifts','influence_log','spy_missions','campaign_members') loop
    for c in select column_name::text from information_schema.columns where table_schema = 'public' and table_name = r.t
             and column_name in ('user_id','buyer_id','attacker_id','defender_id','from_id','to_id','owner','captor') loop
      q := format('insert into _r select created_at, %L, left((to_jsonb(x) - ''id'')::text, 400) from %I x where %I = %L and created_at > now() - interval ''3 days''', r.t || ' (' || c || ')', r.t, c, u);
      begin execute q; exception when others then null; end;
    end loop;
  end loop;
end $$;
select 'الخزينة الآن' as "المصدر", username || ': ' || treasury_stars || ' نجمة = ' || coalesce(tn_coins(treasury_stars), '0') as "التفاصيل", null::text as "الوقت" from _who
union all
select src, info, to_char(at at time zone 'Asia/Muscat', 'MM-DD HH24:MI') from (select * from _r order by at desc limit 200) z;
