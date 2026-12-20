-- رسالة اعتماد المقال دون «سيدي/سيدتي»
CREATE OR REPLACE FUNCTION public.admin_approve_article(p_id bigint, p_stars bigint, p_inf integer, p_res jsonb, p_custom boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles; who profiles; st bigint := greatest(0, coalesce(p_stars, 0)); inf int := greatest(0, coalesce(p_inf, 0));
        w int := greatest(0, coalesce((p_res->>'wood')::int, 0)); i int := greatest(0, coalesce((p_res->>'iron')::int, 0));
        g int := greatest(0, coalesce((p_res->>'grain')::int, 0)); h int := greatest(0, coalesce((p_res->>'horses')::int, 0)); m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'pending' then raise exception 'المقال غير موجود أو اعتُمد من قبل'; end if;
  update articles set status = 'approved', approved_at = now(), reward_stars = st, influence_total = inf, no_bonus = coalesce(p_custom, false),
    prop_res = jsonb_build_object('wood', w, 'iron', i, 'grain', g, 'horses', h) where id = a.id;
  perform inf_tag(case when a.topic_id is not null then 'topic' else 'article' end, a.title);
  perform gift_apply(a.author_id, st, w, i, g, h, '{}'::jsonb, inf);
  select * into who from profiles where id = a.author_id;
  insert into news (body, kind) values (who.username || case when who.gender = 'f' then ' نشرت' else ' نشر' end || ' مقالاً جديداً: «' || a.title || '»', 'article');
  if m is not null then insert into likes (article_id, user_id) values (a.id, m) on conflict do nothing; end if;
  if st + w + i + g + h + inf > 0 then
    insert into direct_messages (from_id, to_id, body) values (m, a.author_id, '§gift:' || jsonb_build_object('maester', true, 'stars', st, 'wood', w, 'iron', i, 'grain', g, 'horses', h, 'units', '{}'::jsonb, 'inf', inf,
      'note', 'اعتُمد مقال' || case when who.gender = 'f' then 'كِ' else 'ك' end || ' «' || a.title || '» ونُشر في صفحة المقالات، وهذه مكافأته.')::text);
  else
    perform maester_letter(a.author_id, 'اعتُمد مقال' || case when who.gender = 'f' then 'كِ' else 'ك' end || ' «' || a.title || '» ونُشر في صفحة المقالات.');
  end if;
end $function$;
grant execute on function admin_approve_article(bigint, bigint, int, jsonb, boolean) to authenticated;
select 'تم' as "رسالة الاعتماد";
