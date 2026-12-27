-- إيقاف مؤقت للحساب: عقوبة الذكاء الاصطناعي توقف الحساب 3 أيام، ويرفعه النظام تلقائياً
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('ai_suspend_days', 3, 'عقوبة مقال الذكاء الاصطناعي: أيام إيقاف الحساب (0 = بلا إيقاف)', 'articles', 91, 0, 365)
on conflict (key) do nothing;
alter table profiles add column if not exists suspend_until timestamptz;
alter table profiles add column if not exists suspend_note text;

-- الإيقاف: يُمنع من كل شيء، وتنتهي جلساته، ويرفعه النظام عند انتهاء المدة
create or replace function suspend_player(p_player uuid, p_days int, p_note text) returns timestamptz
language plpgsql security definer set search_path = public as $$
declare u timestamptz := now() + make_interval(days => greatest(p_days, 1)); p profiles;
begin
  select * into p from profiles where id = p_player for update;
  if not found or p.is_admin then return null; end if;
  if p.banned and p.suspend_until is null then return null; end if; -- موقوف إيقافاً دائماً
  u := greatest(u, coalesce(p.suspend_until, u));
  update profiles set banned = true, suspend_until = u, suspend_note = p_note where id = p_player;
  begin delete from auth.sessions where user_id = p_player; exception when others then null; end;
  begin delete from auth.refresh_tokens where user_id = p_player::text; exception when others then null; end;
  return u;
end $$;
revoke all on function suspend_player(uuid, int, text) from public, anon, authenticated;

create or replace function lift_suspensions() returns void language sql security definer set search_path = public as $$
  update profiles set banned = false, suspend_until = null, suspend_note = null where suspend_until is not null and suspend_until <= now() $$;

-- من لوحة المايستر: إيقاف مؤقت أو رفعه
create or replace function admin_suspend(p_player uuid, p_days int, p_note text default null) returns timestamptz
language plpgsql security definer set search_path = public as $$
declare p profiles; u timestamptz; k text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into p from profiles where id = p_player;
  if not found or p.is_admin then raise exception 'اللاعب غير موجود'; end if;
  k := case when p.gender = 'f' then 'كِ' else 'ك' end;
  if coalesce(p_days, 0) <= 0 then
    if p.suspend_until is null then raise exception 'اللاعب غير موقوف إيقافاً مؤقتاً'; end if;
    update profiles set banned = false, suspend_until = null, suspend_note = null where id = p_player;
    perform maester_letter(p_player, 'رُفع الإيقاف عن حساب' || k || '، فعاد' || case when p.gender = 'f' then 'ت' else '' end || ' ل' || k || ' كل ما في اللعبة.');
    return null;
  end if;
  if p.banned and p.suspend_until is null then raise exception 'اللاعب موقوف إيقافاً دائماً'; end if;
  u := suspend_player(p_player, p_days, coalesce(nullif(trim(coalesce(p_note, '')), ''), 'قرار من المايستر الأكبر'));
  perform maester_letter(p_player, 'أُوقف حساب' || k || ' حتى ' || ar_when(u) || '، فلا ت' || case when p.gender = 'f' then 'دخلين' else 'دخل' end || ' اللعبة حتى تنتهي المدة.' ||
    case when nullif(trim(coalesce(p_note, '')), '') is not null then chr(10) || chr(10) || trim(p_note) else '' end ||
    chr(10) || chr(10) || 'ومن أراد الاستفسار يمكنه مراسلة المايستر الأكبر.');
  return u;
end $$;
grant execute on function admin_suspend(uuid, int, text) to authenticated;

create or replace function admin_suspension(p_player uuid) returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select json_build_object('banned', banned, 'until', suspend_until, 'note', suspend_note) from profiles where id = p_player);
end $$;
grant execute on function admin_suspension(uuid) to authenticated;

do $$ declare src text;
begin
  -- عقوبة الذكاء الاصطناعي توقف الحساب
  src := pg_get_functiondef('public.admin_ai_article(bigint, text)'::regprocedure);
  if position('suspend_player' in src) = 0 then
    src := replace(src, 'pc bigint; parts text[]', 'pc bigint; su timestamptz; parts text[]');
    src := replace(src, 'chr(10) || ''ومن أراد الاستفسار',
      'case when gs(''ai_suspend_days'') > 0 then ''• وأُوقف حساب'' || k || '' مدة '' || gs(''ai_suspend_days'')::int || '' أيام، فلا دخول إلى اللعبة حتى تنتهي المدة'' || chr(10) else '''' end || chr(10) || ''ومن أراد الاستفسار');
    src := replace(src, 'perform maester_letter(a.author_id, t);',
      'perform maester_letter(a.author_id, t);' || E'\n  ' || 'if gs(''ai_suspend_days'') > 0 then su := suspend_player(a.author_id, gs(''ai_suspend_days'')::int, ''مقال مكتوب بالذكاء الاصطناعي''); end if;');
    src := replace(src, '''influence'', pinf);', '''influence'', pinf, ''suspend_until'', su);');
    if position('su := suspend_player' in src) = 0 or position('''suspend_until'', su' in src) = 0 or position('وأُوقف حساب' in src) = 0 then
      raise exception 'لم يُعثر على مواضع التعديل في عقوبة الذكاء الاصطناعي';
    end if;
    execute src;
  end if;
  -- الإيقاف الدائم من بطاقة اللاعب يلغي الإيقاف المؤقت
  src := pg_get_functiondef('public.admin_update_player(uuid, bigint, bigint, jsonb, boolean)'::regprocedure);
  if position('suspend_until' in src) = 0 then
    src := replace(src, 'update public.profiles set banned = p_banned where id = p_id;', 'update public.profiles set banned = p_banned, suspend_until = null, suspend_note = null where id = p_id;');
    if position('suspend_until' in src) = 0 then raise exception 'لم يُعثر على موضع الإيقاف في بطاقة اللاعب'; end if;
    execute src;
  end if;
  -- رفع الإيقاف تلقائياً كل 5 دقائق
  src := pg_get_functiondef('public.system_tick()'::regprocedure);
  if position('lift_suspensions' in src) = 0 then
    src := regexp_replace(src, 'end\s*\$function\$\s*$', '  begin perform lift_suspensions(); exception when others then insert into auto_event_errors (step, err) values (''lift_suspensions'', sqlerrm); end;' || E'\n' || 'end $function$');
    if position('lift_suspensions' in src) = 0 then raise exception 'لم يُعثر على موضع التحديث التلقائي'; end if;
    execute src;
  end if;
end $$;

select case when position('suspend_player' in pg_get_functiondef('public.admin_ai_article(bigint, text)'::regprocedure)) > 0 then 'تم' else 'لا' end as "عقوبة الذكاء الاصطناعي",
  case when position('lift_suspensions' in pg_get_functiondef('public.system_tick()'::regprocedure)) > 0 then 'تم' else 'لا' end as "الرفع التلقائي";
