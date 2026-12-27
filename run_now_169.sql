-- العقوبة من بطاقة اللاعب: تصل رسالتها في محادثة المايستر الأكبر مع اللاعب، فتظهر عندك وعنده
create or replace function admin_penalty(p_player uuid, p_stars bigint, p_res jsonb, p_influence bigint, p_note text) returns json
language plpgsql security definer set search_path = public as $$
declare p profiles; pr player_resources; s bigint; w int; i int; g int; h int; inf bigint; parts text[] := '{}'; k text; t text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into p from profiles where id = p_player for update;
  if not found or p.is_admin then raise exception 'اللاعب غير موجود'; end if;
  select * into pr from player_resources where user_id = p_player for update;
  s := least(greatest(coalesce(p_stars, 0), 0), p.treasury_stars);
  inf := least(greatest(coalesce(p_influence, 0), 0), p.influence);
  w := least(greatest(coalesce((p_res->>'wood')::int, 0), 0), coalesce(pr.wood, 0));
  i := least(greatest(coalesce((p_res->>'iron')::int, 0), 0), coalesce(pr.iron, 0));
  g := least(greatest(coalesce((p_res->>'grain')::int, 0), 0), coalesce(pr.grain, 0));
  h := least(greatest(coalesce((p_res->>'horses')::int, 0), 0), coalesce(pr.horses, 0));
  if s = 0 and inf = 0 and w = 0 and i = 0 and g = 0 and h = 0 then raise exception 'لا شيء يُخصم: حدّد ما تريد خصمه، أو أن اللاعب لا يملكه'; end if;
  update profiles set treasury_stars = treasury_stars - s, influence = influence - inf where id = p_player;
  update player_resources set wood = wood - w, iron = iron - i, grain = grain - g, horses = horses - h where user_id = p_player;
  k := case when p.gender = 'f' then 'كِ' else 'ك' end;
  if w > 0 then parts := parts || (w || ' من الخشب'); end if;
  if i > 0 then parts := parts || (i || ' من الحديد'); end if;
  if g > 0 then parts := parts || (g || ' من الحبوب'); end if;
  if h > 0 then parts := parts || (h || ' من الخيول'); end if;
  t := 'وقعت علي' || k || ' عقوبة، فخُصم من' || k || ':' || chr(10) ||
       case when s > 0 then '• من خزينت' || k || ': ' || tn_coins(s) || chr(10) else '' end ||
       case when array_length(parts, 1) > 0 then '• من مخازن' || k || ': ' || array_to_string(parts, '، ') || chr(10) else '' end ||
       case when inf > 0 then '• وجزء من نفوذ' || k || chr(10) else '' end ||
       case when nullif(trim(coalesce(p_note, '')), '') is not null then chr(10) || trim(p_note) else '' end;
  perform maester_letter(p_player, t);
  return json_build_object('stars', s, 'wood', w, 'iron', i, 'grain', g, 'horses', h, 'influence', inf);
end $$;
grant execute on function admin_penalty(uuid, bigint, jsonb, bigint, text) to authenticated;
select 'تم' as "العقوبة من بطاقة اللاعب",
  (select count(*) from gold_letters where title = 'عقوبة') as "عقوبات سابقة وصلت باسم العباءات الذهبية";
