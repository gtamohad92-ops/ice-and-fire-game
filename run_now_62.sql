-- أكثر اللاعبين كتابة (للمايستر الأكبر)
create or replace function admin_top_writers(p_days int default null)
returns table(id uuid, name text, family_code text, family_name text, articles bigint, words bigint, avg_words int,
              long_articles bigint, short_articles bigint, likes bigint, reads bigint, last_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    select p.id, p.username, p.family_code, f.name_ar, count(a.id), coalesce(sum(a.word_count), 0)::bigint,
           coalesce(round(avg(a.word_count)), 0)::int,
           count(a.id) filter (where a.word_count >= gs('words_long')),
           count(a.id) filter (where a.word_count < gs('min_words')),
           coalesce(sum((select count(*) from likes l where l.article_id = a.id)), 0)::bigint,
           coalesce(sum(a.view_count), 0)::bigint, max(a.created_at)
    from articles a join profiles p on p.id = a.author_id left join families f on f.code = p.family_code
    where a.status = 'approved' and not p.is_admin and (p_days is null or a.created_at > now() - make_interval(days => p_days))
    group by p.id, p.username, p.family_code, f.name_ar
    order by count(a.id) desc, sum(a.word_count) desc limit 100;
end $$;
grant execute on function admin_top_writers(int) to authenticated;
select 'تم' as "أكثر الكتّاب";
