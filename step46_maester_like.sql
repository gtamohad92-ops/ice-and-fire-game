-- ===== إعجاب تلقائي من المايستر الأكبر على كل مقال =====
CREATE OR REPLACE FUNCTION public.likes_after_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles; reader profiles; author profiles; recent int; cnt int;
begin
  select * into a from articles where id = new.article_id for update;
  if a.status <> 'approved' then return new; end if;
  select * into reader from profiles where id = new.user_id;
  if reader.is_admin then return new; end if;  -- إعجاب المايستر تكريم بلا مكافأة
  select * into author from profiles where id = a.author_id;
  if reader.family_code is not distinct from author.family_code then return new; end if;
  if a.rewarded_likes >= gs('max_rewarded_likes') then return new; end if;
  select count(*) into recent from likes l join articles x on x.id = l.article_id
   where l.user_id = new.user_id and x.author_id = a.author_id and l.rewarded
     and l.created_at > now() - interval '7 days';
  if recent >= 3 then return new; end if;

  update likes set rewarded = true where article_id = new.article_id and user_id = new.user_id;
  update articles set rewarded_likes = rewarded_likes + 1, like_reward_stars = like_reward_stars + gs('like_reward'),
                      influence_total = influence_total + gs('like_influence') where id = a.id;
  update profiles set treasury_stars = treasury_stars + gs('like_reward'), influence = influence + gs('like_influence') where id = a.author_id;

  insert into player_resources (user_id) values (a.author_id) on conflict (user_id) do nothing;
  update player_resources set like_counter = like_counter + 1 where user_id = a.author_id returning like_counter into cnt;
  if cnt % 5 = 0 then perform add_resources(a.author_id, 0, 1, 1, 0); end if;
  return new;
end $function$;

create or replace function maester_auto_like() returns trigger
language plpgsql security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if m is not null and new.status = 'approved' and new.author_id <> m then
    insert into likes (article_id, user_id) values (new.id, m) on conflict do nothing;
  end if;
  return new;
end $$;
drop trigger if exists maester_auto_like on articles;
create trigger maester_auto_like after insert on articles for each row execute function maester_auto_like();
revoke all on function maester_auto_like() from public, anon, authenticated;

-- المقالات المنشورة سابقاً
insert into likes (article_id, user_id)
  select a.id, maester_id() from articles a where a.status = 'approved' and maester_id() is not null and a.author_id <> maester_id()
  on conflict do nothing;
select 'تم' as "إعجاب المايستر";
