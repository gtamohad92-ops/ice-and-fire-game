-- دورة مقال الأسبوع: عدّ تنازلي، ومرشحون من مقالات الفترة، ودورة جديدة بعد كل اختيار
create table if not exists best_cycles (
  id serial primary key, started_at timestamptz not null, ends_at timestamptz not null,
  article_id bigint references articles(id) on delete set null, chosen_at timestamptz);
alter table best_cycles enable row level security;
insert into best_cycles (started_at, ends_at)
  select '2026-12-18 00:00:00+04', '2026-12-25 00:00:00+04' where not exists (select 1 from best_cycles);

create or replace function best_cycle_info() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('started_at', c.started_at, 'ends_at', c.ends_at,
    'last', (select json_build_object('id', a.id, 'title', a.title, 'author', p.username, 'family_code', p.family_code, 'chosen_at', b.chosen_at)
             from best_cycles b join articles a on a.id = b.article_id join profiles p on p.id = a.author_id
             where b.chosen_at is not null order by b.chosen_at desc limit 1))
  from best_cycles c where c.chosen_at is null order by c.id desc limit 1 $$;

create or replace function admin_best_candidates()
returns table(id bigint, title text, author text, family_code text, words int, likes bigint, views int, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare st timestamptz;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select b.started_at into st from best_cycles b where b.chosen_at is null order by b.id desc limit 1;
  return query select a.id, a.title, p.username, p.family_code, a.word_count,
      (select count(*) from likes l join profiles lp on lp.id = l.user_id where l.article_id = a.id and not lp.is_admin), a.view_count, a.created_at
    from articles a join profiles p on p.id = a.author_id
    where a.status = 'approved' and not a.best_award and not p.is_admin and a.created_at >= coalesce(st, now() - interval '7 days')
    order by 6 desc, a.view_count desc, a.created_at limit 15;
end $$;
grant execute on function best_cycle_info() to anon, authenticated;
grant execute on function admin_best_candidates() to authenticated;

create or replace function award_best_article(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a articles; g text; cyc best_cycles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' or a.best_award then raise exception 'لا يمكن منح الجائزة لهذا المقال'; end if;
  select * into cyc from best_cycles where chosen_at is null order by id desc limit 1 for update;
  if cyc.id is not null and a.created_at < cyc.started_at then raise exception 'هذا المقال من فترة سابقة، فلا يدخل سباق هذا الأسبوع'; end if;
  update articles set best_award = true, influence_total = influence_total + 100 where id = p_id;
  perform inf_tag('best', a.title);
  update profiles set treasury_stars = treasury_stars + 2940, influence = influence + 100 where id = a.author_id;
  if cyc.id is not null then update best_cycles set article_id = a.id, chosen_at = now() where id = cyc.id; end if;
  insert into best_cycles (started_at, ends_at) values (now(), now() + interval '7 days');
  select gender into g from profiles where id = a.author_id;
  insert into news (body, kind) values ('مقال الأسبوع: «' || a.title || '» ' || case when g = 'f' then 'للكاتبة ' else 'للكاتب ' end || (select username from profiles where id = a.author_id), 'maester');
  perform maester_letter(a.author_id,
    case when g = 'f' then 'سيدتي' else 'سيدي' end || '، وقع اختياري على مقال' || case when g = 'f' then 'كِ' else 'ك' end || ' «' || a.title || '» ليكون مقال الأسبوع في عالم الجليد والنار.' || chr(10) || chr(10)
    || 'وتقديراً ل' || case when g = 'f' then 'ما كتبتِ' else 'ما كتبت' end || '، أُضيف إلى خزينت' || case when g = 'f' then 'كِ' else 'ك' end || ' تنينان، وعلا نفوذ' || case when g = 'f' then 'كِ' else 'ك' end || ' في الممالك، ويحمل مقال' || case when g = 'f' then 'كِ' else 'ك' end || ' وسام مقال الأسبوع.' || chr(10) || chr(10)
    || 'فهنيئاً ل' || case when g = 'f' then 'كِ' else 'ك' end || '، ولتكن هذه بداية لا نهاية.');
end $$;

-- معلومات دورة مقال الأسبوع للمايستر الأكبر وحده
create or replace function best_cycle_info() returns json
language plpgsql stable security definer set search_path = public as $$
declare r json;
begin
  if not is_admin() then return null; end if;
  select json_build_object('started_at', c.started_at, 'ends_at', c.ends_at,
    'last', (select json_build_object('id', a.id, 'title', a.title, 'author', p.username, 'family_code', p.family_code, 'chosen_at', b.chosen_at)
             from best_cycles b join articles a on a.id = b.article_id join profiles p on p.id = a.author_id
             where b.chosen_at is not null order by b.chosen_at desc limit 1)) into r
  from best_cycles c where c.chosen_at is null order by c.id desc limit 1;
  return r;
end $$;
revoke execute on function best_cycle_info() from anon;
select 'تم' as "مقال الأسبوع";
