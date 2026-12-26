-- عقوبة المقالات المكتوبة بالذكاء الاصطناعي + رسائل خاصة من قائد العباءات الذهبية
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('ai_penalty_pct', 2, 'عقوبة مقال الذكاء الاصطناعي: نسبة ما يُخصم من الموارد والنفوذ (%)', 'articles', 90, 0, 100)
on conflict (key) do nothing;

create table if not exists gold_letters (
  id bigserial primary key,
  user_id uuid not null references profiles(id) on delete cascade,
  title text not null,
  body text not null,
  seen boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists gold_letters_user on gold_letters (user_id, id desc);
alter table gold_letters enable row level security;

create or replace function my_gold_letters() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', l.id, 'title', l.title, 'body', l.body, 'created_at', l.created_at, 'seen', l.seen) order by l.id desc), '[]'::json)
  from (select * from gold_letters where user_id = auth.uid() order by id desc limit 50) l $$;
create or replace function mark_gold_letters_read() returns void language sql security definer set search_path = public as $$
  update gold_letters set seen = true where user_id = auth.uid() and not seen $$;
grant execute on function my_gold_letters(), mark_gold_letters_read() to authenticated;

create or replace function admin_ai_article(p_id bigint) returns json
language plpgsql security definer set search_path = public as $$
declare a articles; pr player_resources; pct numeric := gs('ai_penalty_pct'); g text; k text; t text;
        w int; i int; gr int; h int; pw int; pi int; pg int; ph int; inf bigint; pinf bigint; parts text[] := '{}';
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
  if pw > 0 then parts := parts || (pw || ' من الخشب'); end if;
  if pi > 0 then parts := parts || (pi || ' من الحديد'); end if;
  if pg > 0 then parts := parts || (pg || ' من الحبوب'); end if;
  if ph > 0 then parts := parts || (ph || ' من الخيول'); end if;
  select gender into g from profiles where id = a.author_id;
  k := case when g = 'f' then 'كِ' else 'ك' end;
  t := 'ثبت لدى العباءات الذهبية أن مقال' || k || ' «' || a.title || '» مكتوب بالذكاء الاصطناعي، وهذا مخالف لقوانين المملكة.' || chr(10) || chr(10) ||
       'وعليه حُذف المقال من الموقع، واستُردت مكافأته كاملة، وخُصم من' || k || ' فوق ذلك' ||
       case when array_length(parts, 1) > 0 then ' من مخازن' || k || ' ' || array_to_string(parts, '، و') || '، ' else ' ' end ||
       'وجزء من نفوذ' || k || '.' || chr(10) || chr(10) ||
       'ومن أراد الاستفسار عن مقاله يمكنه مراسلة المايستر الأكبر.';
  insert into gold_letters (user_id, title, body) values (a.author_id, 'مخالفة الكتابة بالذكاء الاصطناعي', t);
  return json_build_object('wood', pw, 'iron', pi, 'grain', pg, 'horses', ph, 'influence', pinf);
end $$;
grant execute on function admin_ai_article(bigint) to authenticated;
select 'تم' as "عقوبة الذكاء الاصطناعي";
