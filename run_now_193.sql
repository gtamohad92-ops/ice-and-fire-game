-- حالة سحب المكافأة والنفوذ للمايستر وحده (أعمدتها محجوبة عن قراءة الجدول مباشرة)
create or replace function admin_article_flags(p_id bigint) returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select json_build_object('status', status, 'best_award', best_award, 'stripped', stripped_at is not null,
    'inf_stripped', inf_stripped_at is not null, 'inf_amount', inf_stripped) from articles where id = p_id);
end $$;
grant execute on function admin_article_flags(bigint) to authenticated;

create or replace function admin_stripped_ids() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'full', (select coalesce(json_agg(id), '[]'::json) from articles where stripped_at is not null),
    'inf', (select coalesce(json_agg(id), '[]'::json) from articles where inf_stripped_at is not null and stripped_at is null));
end $$;
grant execute on function admin_stripped_ids() to authenticated;

select (select count(*) from articles where stripped_at is not null) as "مقالات بلا مكافأة",
  (select count(*) from articles where inf_stripped_at is not null) as "مقالات سُحب نفوذها";
