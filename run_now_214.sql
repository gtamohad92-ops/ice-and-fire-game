-- المقال المشبوه: تُحجز مكافأته تلقائياً ولا تصل كاتبه، ولا يكسب من الإعجابات والردود والقراءات حتى يرسلها المايستر
alter table articles add column if not exists reward_held boolean not null default false;

create or replace function articles_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status <> 'approved' then return new; end if;
  if new.write_tracked and not exists (select 1 from profiles where id = new.author_id and is_admin)
     and coalesce((write_verdict(new)->>'sus')::boolean, false) then
    update articles set reward_held = true, no_bonus = true where id = new.id;
  else
    perform publish_rewards(new);
  end if;
  return new;
end $$;

-- زر «أرسل المكافأة»: تصله مكافأة مقاله كاملة كأي مقال، مع رسالة المكافأة المعتادة، ويعود المقال يكسب كغيره
create or replace function admin_release_reward(p_id bigint) returns json
language plpgsql security definer set search_path = public as $$
declare a articles; who profiles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير منشور'; end if;
  if not a.reward_held then raise exception 'مكافأة هذا المقال ليست محجوزة'; end if;
  update articles set reward_held = false, no_bonus = false where id = p_id returning * into a;
  perform publish_rewards(a);
  select * into who from profiles where id = a.author_id;
  return json_build_object('name', who.username, 'coins', a.reward_stars, 'influence', a.influence_total,
    'wood', coalesce((a.prop_res->>'wood')::int, 0), 'iron', coalesce((a.prop_res->>'iron')::int, 0),
    'grain', coalesce((a.prop_res->>'grain')::int, 0), 'horses', coalesce((a.prop_res->>'horses')::int, 0));
end $$;
grant execute on function admin_release_reward(bigint) to authenticated;

-- المكافأة المحجوزة لم تصل الكاتب: فلا يُسحب منه شيء بسببها عند الحذف، ولا تُسحب مرة أخرى
do $$
declare f text; d text; k text := 'select * into a from articles where id = p_id for update;';
begin
  foreach f in array array['admin_remove_article(bigint,text[],text)', 'admin_strip_article(bigint)', 'admin_strip_influence(bigint)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if position('reward_held' in d) > 0 then continue; end if;
    if position(k in d) = 0 then raise exception 'لم أجد موضع التعديل في %', f; end if;
    d := replace(d, k, k || case when f like 'admin_remove%'
      then ' if found and a.reward_held then a.reward_stars := 0; a.influence_total := 0; a.prop_res := null; end if;'
      else ' if found and a.reward_held then raise exception ''مكافأة هذا المقال محجوزة ولم تصل كاتبه أصلاً''; end if;' end);
    execute d;
  end loop;
end $$;

-- خريطة المراقبة للمايستر: مع حالة الحجز
create or replace function admin_write_map() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_object_agg(id, (write_verdict(a)::jsonb || jsonb_build_object('held', a.reward_held))), '{}'::json)
    from (select * from articles where write_tracked order by id desc limit 3000) a);
end $$;

select 'تم' as "حجز مكافأة المقال المشبوه";
