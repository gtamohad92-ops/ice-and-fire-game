-- عدّاد مكافأة الرد: كل ضغطة من المايستر تمنح الرد مكافأة الرد مرة أخرى
create or replace function admin_bonus_comment(p_comment bigint) returns int
language plpgsql security definer set search_path = public as $$
declare c article_comments; t text; n int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into c from article_comments where id = p_comment for update;
  if not found then raise exception 'الرد غير موجود'; end if;
  select title into t from articles where id = c.article_id;
  perform admin_gift(c.author_id, gs('castle_reply_stars')::bigint,
    jsonb_build_object('wood', gs('castle_reply_wood'), 'iron', gs('castle_reply_iron'), 'grain', gs('castle_reply_grain')),
    '{}'::jsonb, 'تقديراً لردّك على «' || t || '»', gs('castle_reply_inf')::int);
  n := coalesce((c.bonus->>'n')::int, 0) + 1;
  update article_comments set bonus = coalesce(bonus, '{}'::jsonb) || jsonb_build_object('at', now(), 'n', n) where id = c.id;
  return n;
end $$;
grant execute on function admin_bonus_comment(bigint) to authenticated;
select 'تم' as "عدّاد مكافأة الرد";
