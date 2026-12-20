-- حذف المقال وهو بانتظار الاعتماد
create or replace function admin_reject_pending(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a articles; g text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'pending' then raise exception 'المقال غير موجود أو لم يعد بانتظار الاعتماد'; end if;
  update articles set status = 'rejected' where id = p_id;
  select gender into g from profiles where id = a.author_id;
  perform maester_letter(a.author_id,
    'لم يُعتمد مقال' || case when g = 'f' then 'كِ' else 'ك' end || ' «' || a.title || '» للنشر.' || chr(10) || chr(10)
    || 'نحرص في عالم الجليد والنار على أن يكون كل ما يُنشر فيه على مستوى يليق بقرّائه، ورأينا أن هذا المقال لم يبلغ ذلك المستوى بعد.' || chr(10) || chr(10)
    || 'ونرحّب بمقال' || case when g = 'f' then 'كِ' else 'ك' end || ' القادم، أعمق تناولاً وأوفى بحثاً، فأبواب النشر مفتوحة دائماً.');
end $$;
grant execute on function admin_reject_pending(bigint) to authenticated;
select 'تم' as "حذف المقال قبل الاعتماد";
