-- الخطوة 2: المقالات والمكافآت (كلها تُحسب في الخادم ولا يمكن التلاعب بها من المتصفح)
-- 1 أيل = 7 نجوم ، 1 قمر = 49 نجماً ، 1 تنين ذهبي = 1470 نجماً

alter table articles add column if not exists best_award boolean not null default false;

-- هل المستخدم الحالي مشرف؟
create or replace function is_admin() returns boolean
language sql security definer stable set search_path = public as $$
  select coalesce((select is_admin from profiles where id = auth.uid()), false)
$$;

-- حماية إدخال المقال: الخادم يحدد الكاتب والحالة وعدد الكلمات
create or replace function articles_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from articles where author_id = auth.uid() and created_at > now() - interval '1 day') >= 5 then
    raise exception 'وصلت إلى الحد اليومي: 5 مقالات في اليوم';
  end if;
  new.author_id := auth.uid();
  new.status := 'pending';
  new.reward_stars := 0;
  new.like_reward_stars := 0;
  new.best_award := false;
  new.approved_at := null;
  new.created_at := now();
  new.title := trim(new.title);
  new.body := trim(new.body);
  if char_length(new.title) < 3 or char_length(new.title) > 120 then
    raise exception 'العنوان من 3 إلى 120 حرفاً';
  end if;
  if char_length(new.body) > 40000 then
    raise exception 'المقال طويل جداً';
  end if;
  new.word_count := coalesce(array_length(regexp_split_to_array(new.body, '\s+'), 1), 0);
  return new;
end $$;

drop trigger if exists trg_articles_before_insert on articles;
create trigger trg_articles_before_insert before insert on articles
for each row execute function articles_before_insert();

-- المشرف يرى كل المقالات (بما فيها المنتظرة)
drop policy if exists "admin reads all articles" on articles;
create policy "admin reads all articles" on articles for select using (is_admin());

-- الموافقة على مقال + صرف المكافأة (حد أقصى مقالان مكافآن في اليوم)
create or replace function approve_article(p_id bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare a articles; r bigint; today_count int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'pending' then raise exception 'المقال غير موجود أو تمت مراجعته'; end if;

  r := case when a.word_count > 1000 then 147
            when a.word_count >= 500 then 98
            when a.word_count >= 200 then 49
            else 0 end;

  select count(*) into today_count from articles
  where author_id = a.author_id and status = 'approved' and reward_stars > 0
    and approved_at > now() - interval '1 day';
  if today_count >= 2 then r := 0; end if;

  update articles set status = 'approved', approved_at = now(), reward_stars = r where id = p_id;
  update profiles set treasury_stars = treasury_stars + r where id = a.author_id;
  return r;
end $$;

-- رفض مقال
create or replace function reject_article(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update articles set status = 'rejected' where id = p_id and status = 'pending';
end $$;

-- جائزة أفضل مقال في الأسبوع: 2 تنين ذهبي (مرة واحدة لكل مقال)
create or replace function award_best_article(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a articles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' or a.best_award then raise exception 'لا يمكن منح الجائزة لهذا المقال'; end if;
  update articles set best_award = true where id = p_id;
  update profiles set treasury_stars = treasury_stars + 2940 where id = a.author_id;
end $$;

-- الإعجاب: 1 أيل للكاتب، بحد أقصى قمر واحد للمقال
create or replace function likes_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare a articles;
begin
  select * into a from articles where id = new.article_id for update;
  if a.status = 'approved' and a.like_reward_stars < 49 then
    update articles set like_reward_stars = like_reward_stars + 7 where id = a.id;
    update profiles set treasury_stars = treasury_stars + 7 where id = a.author_id;
  end if;
  return new;
end $$;

drop trigger if exists trg_likes_after_insert on likes;
create trigger trg_likes_after_insert after insert on likes
for each row execute function likes_after_insert();

-- الإعجاب مسموح فقط على المقالات المنشورة ولغير الكاتب
drop policy if exists "like others only" on likes;
drop policy if exists "like approved others" on likes;
create policy "like approved others" on likes for insert with check (
  user_id = auth.uid() and exists (
    select 1 from articles a where a.id = article_id and a.status = 'approved' and a.author_id <> auth.uid()));

grant execute on function is_admin(), approve_article(bigint), reject_article(bigint), award_best_article(bigint) to authenticated;

-- جعل حسابك مشرفاً
update profiles set is_admin = true where username = 'محمد_ستارك';
