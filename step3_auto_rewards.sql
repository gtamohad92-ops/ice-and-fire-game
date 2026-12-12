-- الخطوة 3: نشر تلقائي ومكافأة تلقائية، وإخفاء قيم المكافآت عن اللاعبين

-- النشر والمكافأة تلقائياً عند كتابة المقال
create or replace function articles_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare words text[]; n int; uniq int; r bigint; today_count int;
begin
  if (select count(*) from articles where author_id = auth.uid() and created_at > now() - interval '1 day') >= 5 then
    raise exception 'وصلت إلى الحد اليومي: 5 مقالات في اليوم';
  end if;
  new.author_id := auth.uid();
  new.title := trim(new.title);
  new.body := trim(new.body);
  if char_length(new.title) < 3 or char_length(new.title) > 120 then
    raise exception 'العنوان من 3 إلى 120 حرفاً';
  end if;
  if char_length(new.body) > 40000 then
    raise exception 'المقال طويل جداً';
  end if;

  words := regexp_split_to_array(lower(new.body), '\s+');
  n := coalesce(array_length(words, 1), 0);
  select count(distinct w) into uniq from unnest(words) w;

  r := case when n > 1000 then 147 when n >= 500 then 98 when n >= 200 then 49 else 0 end;

  -- منع الغش: كلام مكرر (أقل من 40% كلمات مختلفة) لا يُكافأ
  if n > 0 and uniq < n * 0.4 then r := 0; end if;

  -- مقالان مكافآن فقط خلال 24 ساعة
  select count(*) into today_count from articles
  where author_id = auth.uid() and reward_stars > 0 and created_at > now() - interval '1 day';
  if today_count >= 2 then r := 0; end if;

  new.word_count := n;
  new.status := 'approved';
  new.reward_stars := r;
  new.like_reward_stars := 0;
  new.best_award := false;
  new.created_at := now();
  new.approved_at := now();
  return new;
end $$;

create or replace function articles_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.reward_stars > 0 then
    update profiles set treasury_stars = treasury_stars + new.reward_stars where id = new.author_id;
  end if;
  return new;
end $$;

drop trigger if exists trg_articles_after_insert on articles;
create trigger trg_articles_after_insert after insert on articles
for each row execute function articles_after_insert();

drop policy if exists "write own article" on articles;
create policy "write own article" on articles for insert with check (author_id = auth.uid());

-- المايستر يحذف مقالاً مخالفاً ويسترجع ما صُرف عليه
create or replace function remove_article(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a articles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  update profiles set treasury_stars = greatest(0, treasury_stars - a.reward_stars - a.like_reward_stars
      - case when a.best_award then 2940 else 0 end)
  where id = a.author_id;
  update articles set status = 'rejected' where id = p_id;
end $$;

grant execute on function remove_article(bigint) to authenticated;

-- إخفاء قيم المكافآت عن اللاعبين
revoke select on articles from anon, authenticated;
grant select (id, author_id, title, body, word_count, status, created_at, approved_at, best_award)
  on articles to anon, authenticated;

-- نشر أي مقالات كانت بانتظار المراجعة (بدون مكافأة)
update articles set status = 'approved', approved_at = now() where status = 'pending';
