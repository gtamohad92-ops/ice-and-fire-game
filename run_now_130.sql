-- تنبيه المايستر بالأحداث التلقائية: التاجر اللايسيني، تخفيض الخزانة، نداء حرس الليل، مراسيم الملك
do $$ declare src text;
begin
  src := pg_get_functiondef('admin_chat_new'::regproc);
  if position('''events''' in src) = 0 then
    src := replace(src, '''tknight'', (select count(*)', '''events'', (select coalesce(json_agg(json_build_object(''sender'', m.sender, ''title'', m.title, ''at'', m.created_at) order by m.id desc), ''[]''::json)
      from messages m where m.sender in (''merchant'', ''treasury'', ''watch'', ''king'')
      and m.created_at > coalesce((select seen_at from admin_seen where k = ''events''), now() - interval ''3 days'')),
    ''tknight'', (select count(*)');
    execute src;
  end if;
  src := pg_get_functiondef('admin_chat_seen'::regproc);
  if position('''events''' in src) = 0 then
    src := replace(src, 'elsif p_kind in (''tourney'', ''bank'', ''prison'', ''tknight'')', 'elsif p_kind in (''tourney'', ''bank'', ''prison'', ''tknight'', ''events'')');
    execute src;
  end if;
end $$;
-- التاجر الذي وصل اليوم يظهر لك الآن
delete from admin_seen where k = 'events';
select 'تم' as "تنبيه الأحداث";
