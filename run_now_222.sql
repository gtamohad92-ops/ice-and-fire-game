-- فحص تكرار الكلمات على أجزاء من 300 كلمة حتى لا يُظلم المقال الطويل، وإرسال المكافآت التي فاتت
create or replace function article_uniq_ratio(words text[]) returns numeric language plpgsql immutable set search_path = public as $$
declare n int := coalesce(array_length(words, 1), 0); parts int; sz int; s numeric := 0; i int; seg text[];
begin
  if n = 0 then return 0; end if;
  parts := greatest(1, round(n / 300.0)::int);
  sz := ceil(n::numeric / parts)::int;
  for i in 0 .. parts - 1 loop
    seg := words[i * sz + 1 : least(n, (i + 1) * sz)];
    if coalesce(array_length(seg, 1), 0) > 0 then
      s := s + (select count(distinct w) from unnest(seg) w)::numeric / array_length(seg, 1);
    end if;
  end loop;
  return s / parts;
end $$;

do $$
declare d text;
begin
  select pg_get_functiondef('public.articles_before_insert()'::regprocedure) into d;
  if position('uniq >= n * 0.4' in d) = 0 then
    if position('article_uniq_ratio' in d) = 0 then raise exception 'لم أجد شرط التكرار في دالة النشر'; end if;
  else
    d := replace(d, 'uniq >= n * 0.4', 'article_uniq_ratio(words) >= 0.4');
    execute d;
  end if;
end $$;

-- نسب المقالات التي لم تُكافأ بسبب التكرار في آخر 3 أيام
create temp table _miss on commit drop as
select a.id, p.username, a.title, a.word_count,
  round(100 * (select count(distinct w) from unnest(regexp_split_to_array(lower(a.body), '\s+')) w)::numeric
        / greatest(1, array_length(regexp_split_to_array(lower(a.body), '\s+'), 1)), 1) as old_pct,
  round(100 * article_uniq_ratio(regexp_split_to_array(lower(a.body), '\s+')), 1) as new_pct,
  (select count(*) from articles b where b.author_id = a.author_id and b.id <> a.id and b.reward_stars > 0
     and b.created_at between a.created_at - interval '1 day' and a.created_at) as before_cnt
from articles a join profiles p on p.id = a.author_id
where a.status = 'approved' and not p.is_admin and a.created_at > now() - interval '3 days'
  and a.reward_stars = 0 and not coalesce(a.reward_held, false) and a.stripped_at is null
  and a.word_count >= gs('publish_min_words');

do $$
declare m record; a articles; k int; r bigint; inf bigint; res jsonb;
begin
  for m in select * from _miss where new_pct >= 40 and before_cnt < gs('articles_rewarded_per_day') loop
    select * into a from articles where id = m.id;
    k := floor(a.word_count / 100.0)::int;
    r := k * 10; inf := greatest(0, k - 2);
    res := jsonb_build_object('wood', k * 2, 'iron', k, 'grain', k * 2, 'horses', case when k >= 10 then 1 else 0 end);
    if a.topic_id is not null and k > 0 then
      r := r + gs('topic_reward');
      res := jsonb_build_object('wood', k * 4, 'iron', k * 2, 'grain', k * 4, 'horses', case when k >= 10 then 2 else 0 end);
    end if;
    update articles set reward_stars = r, influence_total = inf, prop_res = res where id = a.id returning * into a;
    perform publish_rewards(a);
  end loop;
end $$;

select username as "الكاتب", left(title, 40) as "المقال", word_count as "الكلمات",
  old_pct || '٪' as "النسبة بالطريقة القديمة", new_pct || '٪' as "النسبة بالطريقة الجديدة",
  case when new_pct >= 40 and before_cnt < gs('articles_rewarded_per_day') then 'أُرسلت مكافأته الآن'
       when new_pct >= 40 then 'تجاوز حد المقالات المكافأة'
       else 'فيه تكرار حقيقي، لا مكافأة' end as "النتيجة"
from _miss order by id;
