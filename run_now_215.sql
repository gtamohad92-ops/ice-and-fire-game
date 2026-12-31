-- الرد على رسالة بعينها في رسائل اللاعبين إلى المايستر
alter table direct_messages add column if not exists reply_to bigint references direct_messages(id) on delete set null;

create or replace function admin_mail_reply(p_player uuid, p_body text, p_reply_to bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_reply_to is not null and not exists (select 1 from direct_messages d where d.id = p_reply_to
       and ((d.from_id = p_player and d.to_id = m) or (d.from_id = m and d.to_id = p_player))) then
    raise exception 'الرسالة التي ترد عليها غير موجودة';
  end if;
  perform admin_mail_reply(p_player, p_body);
  if p_reply_to is not null then
    update direct_messages set reply_to = p_reply_to
      where id = (select max(id) from direct_messages where from_id = m and to_id = p_player and created_at > now() - interval '1 minute');
  end if;
end $$;
grant execute on function admin_mail_reply(uuid, text, bigint) to authenticated;

-- الاقتباسات في المحادثة: للمايستر مع لاعب، وللاعب مع المايستر
create or replace function dm_quotes(p_player uuid default null) returns table(id bigint, reply_to bigint, q_body text, q_mine boolean)
language plpgsql stable security definer set search_path = public as $$
declare m uuid := maester_id(); p uuid; me uuid;
begin
  if is_admin() then p := p_player; me := m; else p := auth.uid(); me := auth.uid(); end if;
  if p is null then return; end if;
  return query select d.id, q.id, q.body, q.from_id = me from direct_messages d join direct_messages q on q.id = d.reply_to
    where ((d.from_id = p and d.to_id = m) or (d.from_id = m and d.to_id = p)) order by d.id desc limit 300;
end $$;
grant execute on function dm_quotes(uuid) to authenticated;

select 'تم' as "الرد على الرسائل";
