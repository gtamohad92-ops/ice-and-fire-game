-- إصلاح: إذن قراءة مقتطف المقالات + مكافأة المقال المقترحة للمايستر فقط
grant select (excerpt) on articles to anon, authenticated;

create or replace function admin_article_reward(p_id bigint) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مسموح'; end if;
  return (select json_build_object('reward_stars', reward_stars, 'influence_total', influence_total, 'prop_res', prop_res) from articles where id = p_id);
end $$;
grant execute on function admin_article_reward(bigint) to authenticated;
select 'تم' as "إصلاح المقالات";
