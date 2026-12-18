-- ===== تعديل أسماء اللاعبين (للمايستر فقط) =====
create or replace function admin_rename_player(p_id uuid, p_first text, p_custom text, p_notify boolean) returns text
language plpgsql security definer set search_path = public as $$
declare t profiles; fam families; newname text; fn text := t.first_name;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into t from profiles where id = p_id for update;
  if not found or t.is_admin then raise exception 'اللاعب غير موجود'; end if;
  select * into fam from families where code = t.family_code;
  p_custom := nullif(regexp_replace(trim(coalesce(p_custom, '')), '\s+', ' ', 'g'), '');
  if p_custom is not null then
    if char_length(p_custom) < 3 or char_length(p_custom) > 30 then raise exception 'الاسم الكامل من 3 إلى 30 حرفاً'; end if;
    if p_custom !~ '^[ء-ي ]+$' then raise exception 'الاسم الكامل بالحروف العربية فقط'; end if;
    newname := p_custom; fn := split_part(p_custom, ' ', 1);
  else
    fn := trim(coalesce(p_first, ''));
    if fn !~ '^[ء-ي]{2,15}$' then raise exception 'الاسم الأول كلمة واحدة بالعربية، من حرفين إلى 15 حرفاً'; end if;
    newname := full_player_name(fn, fam.name_ar);
  end if;
  if newname = t.username then return 'لم يتغير الاسم'; end if;
  if exists (select 1 from profiles where lower(username) = lower(newname) and id <> p_id) then raise exception 'الاسم «%» مستخدم للاعب آخر', newname; end if;
  update profiles set username = newname, first_name = fn where id = p_id;
  -- تحديث الاسم في السجلات المعروضة
  update battles set attacker_name = newname where attacker_id = p_id;
  update battles set defender_name = newname where defender_id = p_id;
  update spy_missions set holder_name = newname where holder_id = p_id;
  update royal_decrees set king_name = newname where king_id = p_id;
  insert into activity_log (user_id, user_name, kind, body) values (p_id, newname, 'admin', 'غيّر المايستر الأكبر الاسم من «' || t.username || '» إلى «' || newname || '»');
  if p_notify and maester_id() is not null then
    insert into direct_messages (from_id, to_id, body) values (maester_id(), p_id,
      'تحية لك،' || chr(10) || chr(10) || 'صار اسمك في الممالك السبع: ' || newname || '.' || chr(10) || chr(10) || 'المايستر الأكبر');
  end if;
  return 'صار الاسم: ' || newname;
end $$;
grant execute on function admin_rename_player(uuid, text, text, boolean) to authenticated;
select 'تم' as "تعديل الأسماء";
