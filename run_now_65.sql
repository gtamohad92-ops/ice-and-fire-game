-- هدايا المايستر للاعبين، وحذف المقال مع رسالة لصاحبه
create or replace function admin_gift(p_player uuid, p_stars bigint, p_res jsonb, p_units jsonb, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare t profiles; w int := greatest(0, coalesce((p_res->>'wood')::int, 0)); i int := greatest(0, coalesce((p_res->>'iron')::int, 0));
        g int := greatest(0, coalesce((p_res->>'grain')::int, 0)); h int := greatest(0, coalesce((p_res->>'horses')::int, 0));
        st bigint := greatest(0, coalesce(p_stars, 0)); u jsonb := '{}'::jsonb; k text; q int; payload jsonb;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into t from profiles where id = p_player for update;
  if not found or t.is_admin then raise exception 'اللاعب غير موجود'; end if;
  if p_units is not null then
    for k in select jsonb_object_keys(p_units) loop
      q := greatest(0, coalesce((p_units->>k)::int, 0));
      if q > 0 and exists (select 1 from units where code = k) then
        insert into armies (user_id, unit, quantity) values (p_player, k, q) on conflict (user_id, unit) do update set quantity = armies.quantity + q;
        u := u || jsonb_build_object(k, q);
      end if;
    end loop;
  end if;
  if st = 0 and w + i + g + h = 0 and u = '{}'::jsonb then raise exception 'حدّد ما تريد إرساله'; end if;
  if st > 0 then update profiles set treasury_stars = treasury_stars + st where id = p_player; end if;
  if w + i + g + h > 0 then perform add_resources(p_player, w, i, g, h); end if;
  payload := jsonb_build_object('maester', true, 'stars', st, 'wood', w, 'iron', i, 'grain', g, 'horses', h, 'units', u, 'note', nullif(trim(coalesce(p_note, '')), ''));
  insert into direct_messages (from_id, to_id, body) values (maester_id(), p_player, '§gift:' || payload::text);
  perform log_act(p_player, 'admin', 'هدية من المايستر الأكبر: ' || payload::text);
end $$;
grant execute on function admin_gift(uuid, bigint, jsonb, jsonb, text) to authenticated;

create or replace function remove_article(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a articles; g text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  perform inf_tag('removed', a.title);
  update profiles set
    treasury_stars = greatest(0, treasury_stars - a.reward_stars - a.like_reward_stars - case when a.best_award then 2940 else 0 end),
    influence = greatest(0, influence - a.influence_total)
  where id = a.author_id;
  update articles set status = 'rejected' where id = p_id;
  select gender into g from profiles where id = a.author_id;
  perform maester_letter(a.author_id,
    case when g = 'f' then 'سيدتي' else 'سيدي' end || '، حُذف مقال' || case when g = 'f' then 'كِ' else 'ك' end || ' «' || a.title || '» من الموقع.' || chr(10) || chr(10)
    || 'نحرص في عالم الجليد والنار على أن يكون كل ما يُنشر فيه على مستوى يليق بقرّائه، ورأينا أن هذا المقال لم يبلغ ذلك المستوى بعد.' || chr(10) || chr(10)
    || 'ونرحّب بمقال' || case when g = 'f' then 'كِ' else 'ك' end || ' القادم، أعمق تناولاً وأوفى بحثاً، فأبواب النشر مفتوحة دائماً.');
end $$;
select 'تم' as "الهدايا وحذف المقالات";
