-- رسائل جماعية بأسماء المرسلين: العباءات الذهبية، البنك الحديدي، قيّم المباريات
create or replace function admin_send_as(p_sender text, p_title text, p_body text) returns bigint
language plpgsql security definer set search_path = public as $$
declare new_id bigint;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_sender not in ('gold', 'bank', 'tourney') then raise exception 'مرسل غير معروف'; end if;
  p_title := trim(p_title); p_body := trim(p_body);
  if char_length(p_title) < 2 or char_length(p_title) > 150 then raise exception 'العنوان من 2 إلى 150 حرفاً'; end if;
  if char_length(p_body) < 2 or char_length(p_body) > 10000 then raise exception 'نص الرسالة قصير أو طويل جداً'; end if;
  insert into messages (title, body, sender) values (p_title, p_body, p_sender) returning id into new_id;
  return new_id;
end $$;
grant execute on function admin_send_as(text, text, text) to authenticated;
select 'تم' as "الرسائل الجماعية";
