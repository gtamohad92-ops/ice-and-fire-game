-- سحب نفوذ مقال بعينه بصمت، ولا يكسب منه نفوذاً بعد ذلك
alter table articles add column if not exists inf_stripped_at timestamptz;
alter table articles add column if not exists inf_stripped bigint not null default 0;

create or replace function admin_player_articles(p_player uuid) returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(json_build_object('id', a.id, 'title', a.title, 'category', a.category, 'approved_at', a.approved_at, 'words', a.word_count,
      'views', a.view_count, 'likes', (select count(*) from likes l where l.article_id = a.id), 'comments', (select count(*) from article_comments c where c.article_id = a.id),
      'influence', a.influence_total, 'topic', a.topic_id is not null, 'best', a.best_award, 'stripped', a.stripped_at is not null,
      'inf_stripped_at', a.inf_stripped_at, 'inf_stripped', a.inf_stripped) order by a.approved_at desc)
    from articles a where a.author_id = p_player and a.status = 'approved'), '[]'::json);
end $$;
grant execute on function admin_player_articles(uuid) to authenticated;

create or replace function admin_strip_influence(p_id bigint) returns json language plpgsql security definer set search_path = public as $$
declare a articles; d bigint;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير منشور'; end if;
  if a.inf_stripped_at is not null then raise exception 'سُحب نفوذ هذا المقال من قبل'; end if;
  select least(coalesce(influence, 0), coalesce(a.influence_total, 0)) into d from profiles where id = a.author_id for update;
  perform inf_tag('stripped', a.title);
  update profiles set influence = influence - d where id = a.author_id;
  update articles set influence_total = 0, inf_stripped_at = now(), inf_stripped = d where id = p_id;
  return json_build_object('influence', d);
end $$;
grant execute on function admin_strip_influence(bigint) to authenticated;

-- أي نفوذ جديد من مقال سُحب نفوذه يُسترد فوراً من صاحبه
create or replace function articles_inf_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare d bigint;
begin
  if old.inf_stripped_at is not null and new.influence_total > old.influence_total then
    d := new.influence_total - old.influence_total;
    perform inf_tag('stripped', new.title);
    update profiles set influence = greatest(0, influence - d) where id = new.author_id;
    new.influence_total := old.influence_total;
  end if;
  return new;
end $$;
drop trigger if exists trg_articles_inf_guard on articles;
create trigger trg_articles_inf_guard before update of influence_total on articles for each row execute function articles_inf_guard();

select 'تم' as "سحب نفوذ المقال";
