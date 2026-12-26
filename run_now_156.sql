-- سيد العائلة يعيّن حماة قلاع عائلته ويزيلهم (كل لاعب يحمي قلعة واحدة فقط)
create or replace function head_castle_members() returns json
language sql stable security definer set search_path = public as $$
  select case when me.family_code is null or family_head_id(me.family_code) is distinct from me.id then null else
    (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'holds', (select c.name_ar from castles c where c.holder_id = p.id limit 1))
      order by (p.id = me.id) desc, p.username), '[]'::json)
     from profiles p where p.family_code = me.family_code and not p.is_admin and not p.banned) end
  from profiles me where me.id = auth.uid() $$;
grant execute on function head_castle_members() to authenticated;

create or replace function head_set_castle(p_castle integer, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; c castles; u profiles; old uuid; prev text;
begin
  select * into me from profiles where id = auth.uid();
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if me.family_code is null or c.owner_family is distinct from me.family_code then raise exception 'هذه القلعة ليست لعائلتك'; end if;
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'تعيين حماة القلاع لسيد العائلة وحده'; end if;
  old := c.holder_id;
  if p_user is null then
    if old is null then raise exception 'لا حامي لهذه القلعة'; end if;
    update castles set holder_id = null where id = p_castle;
    if old <> me.id then perform maester_letter(old, 'أعفاك ' || me.username || '، سيد عائلتك، من حماية ' || c.name_ar || '، وعاد حرس العائلة يحرسها.'); end if;
    insert into news (body, kind) values (c.name_ar || ' عادت إلى حماية حرس العائلة', 'castle');
    return;
  end if;
  select * into u from profiles where id = p_user;
  if not found or u.family_code is distinct from me.family_code or u.banned or u.is_admin then raise exception 'هذا اللاعب ليس من عائلتك'; end if;
  if old = p_user then raise exception 'هو حامي هذه القلعة بالفعل'; end if;
  select name_ar into prev from castles where holder_id = p_user and id <> p_castle limit 1;
  update castles set holder_id = null where holder_id = p_user and id <> p_castle;
  update castles set holder_id = p_user where id = p_castle;
  if old is not null and old <> me.id then perform maester_letter(old, 'أعفاك ' || me.username || '، سيد عائلتك، من حماية ' || c.name_ar || '، وعيّن ' || u.username || ' حامياً لها.'); end if;
  if p_user <> me.id then perform maester_letter(p_user, 'عيّنك ' || me.username || '، سيد عائلتك، حامياً لـ' || c.name_ar ||
    case when prev is not null then '، وخرجت ' || prev || ' من حمايتك، فاللاعب لا يحمي إلا قلعة واحدة.' else '.' end); end if;
  insert into news (body, kind) values (u.username || case when u.gender = 'f' then ' أصبحت حامية ' else ' أصبح حامي ' end || c.name_ar, 'castle');
end $$;
grant execute on function head_set_castle(integer, uuid) to authenticated;
select 'تم' as "حماة القلاع";
