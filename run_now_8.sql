-- شغّل هذا الملف كاملاً مرة واحدة (شريط الأخبار)
-- الخطوة 15: شريط الأخبار

create table if not exists news (
  id bigserial primary key,
  body text not null,
  kind text not null default 'maester',
  created_at timestamptz not null default now()
);
alter table news enable row level security;
drop policy if exists "news readable" on news;
create policy "news readable" on news for select using (true);
grant select on news to anon, authenticated;

-- المايستر يكتب خبراً أو يحذفه
create or replace function post_news(p_body text) returns bigint
language plpgsql security definer set search_path = public as $$
declare nid bigint;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 3 or char_length(p_body) > 200 then raise exception 'الخبر من 3 إلى 200 حرف'; end if;
  insert into news (body, kind) values (p_body, 'maester') returning id into nid;
  return nid;
end $$;
create or replace function delete_news(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  delete from news where id = p_id;
end $$;
grant execute on function post_news(text), delete_news(bigint) to authenticated;

-- أخبار تلقائية
create or replace function news_on_player() returns trigger
language plpgsql security definer set search_path = public as $$
declare f families;
begin
  if new.is_admin then return new; end if;
  select * into f from families where code = new.family_code;
  insert into news (body, kind) values (new.username || case when new.gender = 'f' then ' انضمت إلى ' else ' انضم إلى ' end || coalesce(f.name_ar, 'الممالك السبع') || ' في ' || coalesce(f.region, ''), 'join');
  return new;
end $$;
drop trigger if exists trg_news_player on profiles;
create trigger trg_news_player after insert on profiles for each row execute function news_on_player();

create or replace function news_on_article() returns trigger
language plpgsql security definer set search_path = public as $$
declare who profiles;
begin
  select * into who from profiles where id = new.author_id;
  insert into news (body, kind) values (who.username || case when who.gender = 'f' then ' نشرت' else ' نشر' end || ' مقالاً جديداً: «' || new.title || '»', 'article');
  return new;
end $$;
drop trigger if exists trg_news_article on articles;
create trigger trg_news_article after insert on articles for each row execute function news_on_article();

create or replace function news_on_best() returns trigger
language plpgsql security definer set search_path = public as $$
declare who text;
begin
  if new.best_award and not old.best_award then
    select username into who from profiles where id = new.author_id;
    insert into news (body, kind) values ('أفضل مقال هذا الأسبوع: «' || new.title || '» بقلم ' || who, 'best');
  end if;
  return new;
end $$;
drop trigger if exists trg_news_best on articles;
create trigger trg_news_best after update of best_award on articles for each row execute function news_on_best();

create or replace function news_on_battle() returns trigger
language plpgsql security definer set search_path = public as $$
declare ag text; dg text;
begin
  select gender into ag from profiles where id = new.attacker_id;
  select gender into dg from profiles where id = new.defender_id;
  insert into news (body, kind) values (
    case when new.attacker_won
      then new.attacker_name || case when ag = 'f' then ' هاجمت ' else ' هاجم ' end || new.defender_name
           || case when ag = 'f' then ' وانتصرت ' else ' وانتصر ' end || case when dg = 'f' then 'عليها' else 'عليه' end
      else new.defender_name || case when dg = 'f' then ' صدّت' else ' صدّ' end || ' هجوم ' || new.attacker_name end, 'battle');
  return new;
end $$;
drop trigger if exists trg_news_battle on battles;
create trigger trg_news_battle after insert on battles for each row execute function news_on_battle();

create or replace function news_on_topic() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into news (body, kind) values ('موضوع الأسبوع الجديد: ' || new.title, 'topic');
  return new;
end $$;
drop trigger if exists trg_news_topic on weekly_topics;
create trigger trg_news_topic after insert on weekly_topics for each row execute function news_on_topic();
