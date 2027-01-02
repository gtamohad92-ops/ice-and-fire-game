-- الدورات: «مناسبة» لها اسم ومكان، و«مكان» له المكان فقط
alter table tourneys add column if not exists kind text;
update tourneys set kind = case when place is not null then 'place' else 'occasion' end where kind is null;

do $$
declare d text; n text;
begin
  if exists (select 1 from pg_proc where proname = 'admin_tourney_save' and pronargs = 8) then return; end if;
  d := pg_get_functiondef('public.admin_tourney_save(text,text,timestamptz,timestamptz,bigint,bigint,boolean)'::regprocedure);
  n := replace(d, 'p_announce boolean)', 'p_announce boolean, p_place text)');
  n := replace(n, 'pl := case when p_kind = ''place'' then p_name end;',
                  'pl := case when p_kind = ''place'' then p_name else nullif(trim(coalesce(p_place, '''')), '''') end;
  if pl is not null and char_length(pl) > 40 then raise exception ''المكان 40 حرفاً على الأكثر''; end if;');
  n := replace(n, '  if p_announce then', '  update tourneys set kind = p_kind where id = t.id;
  if p_announce then');
  if position('p_place text' in n) = 0 or position('nullif(trim(coalesce(p_place' in n) = 0 or position('set kind = p_kind' in n) = 0 then
    raise exception 'لم يُعثر على مواضع التعديل في admin_tourney_save'; end if;
  execute n;
  drop function public.admin_tourney_save(text, text, timestamptz, timestamptz, bigint, bigint, boolean);
end $$;
revoke execute on function admin_tourney_save(text, text, timestamptz, timestamptz, bigint, bigint, boolean, text) from public, anon;
grant execute on function admin_tourney_save(text, text, timestamptz, timestamptz, bigint, bigint, boolean, text) to authenticated;

-- نوع الدورة في لوحة المايستر
do $$
declare d text := pg_get_functiondef('public.admin_tourney()'::regprocedure);
begin
  if position('''kind''' in d) > 0 then return; end if;
  if position('json_build_object(''id'', t.id,' in d) = 0 then raise exception 'لم يُعثر على موضع التعديل في admin_tourney'; end if;
  execute replace(d, 'json_build_object(''id'', t.id,', 'json_build_object(''id'', t.id, ''kind'', t.kind,');
end $$;

select 'تم' as "مناسبة ومكان في الدورات";
