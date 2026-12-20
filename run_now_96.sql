-- حذف رسائل المايستر الأكبر من محادثات اللاعبين
create or replace function admin_delete_dm(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مسموح'; end if;
  delete from direct_messages where id = p_id and from_id = maester_id();
  if not found then raise exception 'لا تُحذف إلا رسائلك'; end if;
end $$;
grant execute on function admin_delete_dm(bigint) to authenticated;
select 'تم' as "حذف الرسائل";
