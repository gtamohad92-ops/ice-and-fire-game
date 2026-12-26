-- المايستر الأكبر يعيّن أي لاعب حامياً لأي قلعة، ولو من خارج عائلتها (فتنتقل القلعة إلى عائلته)
create or replace function admin_assign_castle(p_castle int, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare c castles; u profiles; old uuid; prev text; fam text; k text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  select * into u from profiles where id = p_user;
  if not found or u.is_admin or u.banned then raise exception 'اللاعب غير موجود'; end if;
  if u.family_code is null then raise exception 'اللاعب بلا عائلة'; end if;
  if c.holder_id = u.id then raise exception 'هو حامي هذه القلعة بالفعل'; end if;
  old := c.holder_id;
  select name_ar into prev from castles where holder_id = u.id and id <> p_castle limit 1;
  update castles set holder_id = null where holder_id = u.id and id <> p_castle;
  update castles set holder_id = u.id, owner_family = u.family_code where id = p_castle;
  select name_ar into fam from families where code = u.family_code;
  k := case when u.gender = 'f' then 'كِ' else 'ك' end;
  if old is not null then perform maester_letter(old, 'بأمر المايستر الأكبر أُعفيت من حماية ' || c.name_ar || '.'); end if;
  perform maester_letter(u.id, case when u.gender = 'f' then 'بأمر المايستر الأكبر صرتِ حامية لـ' else 'بأمر المايستر الأكبر صرتَ حامياً لـ' end || c.name_ar ||
    case when c.owner_family is distinct from u.family_code then '، وانتقلت القلعة إلى ' || fam else '' end ||
    case when prev is not null then '، وخرجت ' || prev || ' من حمايت' || k || '، فاللاعب لا يحمي إلا قلعة واحدة' else '' end || '.');
  insert into news (body, kind) values (u.username || case when u.gender = 'f' then ' أصبحت حامية ' else ' أصبح حامي ' end || c.name_ar ||
    case when c.owner_family is distinct from u.family_code then '، وانتقلت القلعة إلى ' || fam else '' end, 'castle');
end $$;
grant execute on function admin_assign_castle(int, uuid) to authenticated;
select 'تم' as "تعيين حماة القلاع";
