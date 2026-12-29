-- ردود المايستر الأكبر على المقالات تظهر في شريط الأخبار، وتُحذف معه إذا حُذف الرد
alter table news add column if not exists article_id bigint;
alter table news add column if not exists comment_id bigint references article_comments(id) on delete cascade;
grant select (article_id, comment_id) on news to anon, authenticated;

create or replace function news_maester_reply() returns trigger language plpgsql security definer set search_path = public as $$
declare a record;
begin
  if not exists (select 1 from profiles where id = new.author_id and is_admin) then return new; end if;
  select ar.title, p.username into a from articles ar left join profiles p on p.id = ar.author_id where ar.id = new.article_id;
  if not found then return new; end if;
  insert into news (body, kind, article_id, comment_id) values (
    'المايستر الأكبر ردّ على ' || case when new.parent_id is not null and coalesce(new.reply_to_name, '') <> '' then new.reply_to_name || ' في مقال «' || a.title || '»'
      else 'مقال «' || a.title || '»' || coalesce(' لـ' || a.username, '') end,
    'mreply', new.article_id, new.id);
  return new;
exception when others then return new;
end $$;
drop trigger if exists trg_news_maester_reply on article_comments;
create trigger trg_news_maester_reply after insert on article_comments for each row execute function news_maester_reply();

select 'تم' as "ردود المايستر في الشريط";
