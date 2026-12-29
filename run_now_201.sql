-- المقالات: 6 في اليوم، وكلها تُكافأ، وساعة كاملة بين المقال والذي بعده
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('article_gap_min', 60, 'أقل مدة بين مقال والذي بعده (دقيقة)، 0 = بلا انتظار', 'articles', 3, 0, 1440)
on conflict (key) do nothing;
update game_settings set value = 6 where key in ('articles_per_day', 'articles_rewarded_per_day');
update game_settings set value = 60 where key = 'article_gap_min';

create or replace function trg_articles_gap() returns trigger language plpgsql security definer set search_path = public as $$
declare last timestamptz; g int := coalesce(gs('article_gap_min'), 0)::int; m int;
begin
  if g <= 0 or exists (select 1 from profiles where id = new.author_id and is_admin) then return new; end if;
  select max(created_at) into last from articles where author_id = new.author_id;
  if last is not null and last > now() - make_interval(mins => g) then
    m := ceil(extract(epoch from last + make_interval(mins => g) - now()) / 60.0)::int;
    raise exception 'يمكنك نشر مقالك التالي بعد %', case when m = 1 then 'دقيقة' when m = 2 then 'دقيقتين' when m <= 10 then m || ' دقائق' else m || ' دقيقة' end;
  end if;
  return new;
end $$;
drop trigger if exists trg_articles_ac_gap on articles;
create trigger trg_articles_ac_gap before insert on articles for each row execute function trg_articles_gap();

select key as "الإعداد", value as "القيمة" from game_settings where key in ('articles_per_day', 'articles_rewarded_per_day', 'article_gap_min') order by key;
