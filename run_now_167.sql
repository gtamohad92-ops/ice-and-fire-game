-- عقوبة الذكاء الاصطناعي: تشمل الخزينة أيضاً، وتُذكر الأرقام في الرسالة، وتُضاف ملاحظة المايستر
drop function if exists admin_ai_article(bigint);
update game_settings set label = 'عقوبة مقال الذكاء الاصطناعي: نسبة ما يُخصم من الخزينة والموارد والنفوذ (%)' where key = 'ai_penalty_pct';
create or replace function admin_ai_article(p_id bigint, p_note text default null) returns json
language plpgsql security definer set search_path = public as $$
declare a articles; pr player_resources; pct numeric := gs('ai_penalty_pct'); g text; k text; t text;
        w int; i int; gr int; h int; pw int; pi int; pg int; ph int; inf bigint; pinf bigint; tr bigint; pc bigint; parts text[] := '{}';
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  perform inf_tag('removed', a.title);
  -- سحب مكافأة المقال
  update profiles set
    treasury_stars = greatest(0, treasury_stars - a.reward_stars - a.like_reward_stars - case when a.best_award then 2940 else 0 end),
    influence = greatest(0, influence - a.influence_total)
  where id = a.author_id;
  w := coalesce((a.prop_res->>'wood')::int, 0); i := coalesce((a.prop_res->>'iron')::int, 0); gr := coalesce((a.prop_res->>'grain')::int, 0); h := coalesce((a.prop_res->>'horses')::int, 0);
  update player_resources set wood = greatest(0, wood - w), iron = greatest(0, iron - i), grain = greatest(0, grain - gr), horses = greatest(0, horses - h) where user_id = a.author_id;
  update articles set status = 'rejected' where id = p_id;
  -- العقوبة
  select * into pr from player_resources where user_id = a.author_id for update;
  pw := ceil(coalesce(pr.wood, 0) * pct / 100); pi := ceil(coalesce(pr.iron, 0) * pct / 100);
  pg := ceil(coalesce(pr.grain, 0) * pct / 100); ph := ceil(coalesce(pr.horses, 0) * pct / 100);
  update player_resources set wood = wood - pw, iron = iron - pi, grain = grain - pg, horses = horses - ph where user_id = a.author_id;
  select influence into inf from profiles where id = a.author_id;
  pinf := ceil(coalesce(inf, 0) * pct / 100);
  update profiles set influence = greatest(0, influence - pinf) where id = a.author_id;
  select treasury_stars into tr from profiles where id = a.author_id;
  pc := ceil(coalesce(tr, 0) * pct / 100);
  update profiles set treasury_stars = greatest(0, treasury_stars - pc) where id = a.author_id;
  if pw > 0 then parts := parts || (pw || ' من الخشب'); end if;
  if pi > 0 then parts := parts || (pi || ' من الحديد'); end if;
  if pg > 0 then parts := parts || (pg || ' من الحبوب'); end if;
  if ph > 0 then parts := parts || (ph || ' من الخيول'); end if;
  select gender into g from profiles where id = a.author_id;
  k := case when g = 'f' then 'كِ' else 'ك' end;
  t := 'ثبت لدى العباءات الذهبية أن مقال' || k || ' «' || a.title || '» مكتوب بالذكاء الاصطناعي، وهذا مخالف لقوانين المملكة.' || chr(10) || chr(10) ||
       'وعليه حُذف المقال من الموقع، واستُردت مكافأته كاملة، وخُصم من' || k || ' فوق ذلك:' || chr(10) ||
       case when pc > 0 then '• من خزينت' || k || ': ' || tn_coins(pc) || chr(10) else '' end ||
       case when array_length(parts, 1) > 0 then '• من مخازن' || k || ': ' || array_to_string(parts, '، ') || chr(10) else '' end ||
       '• وجزء من نفوذ' || k || chr(10) ||
       case when nullif(trim(coalesce(p_note, '')), '') is not null then chr(10) || trim(p_note) || chr(10) else '' end ||
       chr(10) || 'ومن أراد الاستفسار عن مقاله يمكنه مراسلة المايستر الأكبر.';
  insert into gold_letters (user_id, title, body) values (a.author_id, 'مخالفة الكتابة بالذكاء الاصطناعي', t);
  return json_build_object('name', (select username from profiles where id = a.author_id), 'coins', pc, 'wood', pw, 'iron', pi, 'grain', pg, 'horses', ph, 'influence', pinf);
end $$;
grant execute on function admin_ai_article(bigint, text) to authenticated;
select 'تم' as "عقوبة الذكاء الاصطناعي";
