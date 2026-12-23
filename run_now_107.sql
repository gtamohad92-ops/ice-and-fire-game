-- رفض المقال مع أسباب الرفض
drop function if exists admin_reject_pending(bigint);
create or replace function admin_reject_pending(p_id bigint, p_reasons text[] default '{}', p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare a articles; g text; k text; body text; rs text := '';
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'pending' then raise exception 'المقال غير موجود أو لم يعد بانتظار الاعتماد'; end if;
  update articles set status = 'rejected' where id = p_id;
  select gender into g from profiles where id = a.author_id;
  k := case when g = 'f' then 'كِ' else 'ك' end;
  foreach body in array coalesce(p_reasons, '{}') loop
    if length(trim(body)) > 0 then rs := rs || chr(10) || '• ' || left(trim(body), 300); end if;
  end loop;
  body := 'لم يُعتمد مقال' || k || ' «' || a.title || '» للنشر.';
  if rs <> '' then body := body || chr(10) || chr(10) || 'وذلك للأسباب التالية:' || rs; end if;
  if length(trim(coalesce(p_note, ''))) > 0 then body := body || chr(10) || chr(10) || left(trim(p_note), 600); end if;
  body := body || chr(10) || chr(10) || 'نحرص في عالم الجليد والنار على أن يكون كل ما يُنشر فيه على مستوى يليق بقرّائه. ونرحّب بمقال' || k || ' القادم، فأبواب النشر مفتوحة دائماً.';
  perform maester_letter(a.author_id, body);
end $$;
grant execute on function admin_reject_pending(bigint, text[], text) to authenticated;
select 'تم' as "أسباب الرفض";
