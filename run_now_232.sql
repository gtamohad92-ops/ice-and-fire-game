-- تنبيهات المايستر برسائل مجالس التحالفات الحرة (شغّل run_now_230 قبله)
create table if not exists fa_admin_reads (
  alliance_id bigint primary key references free_alliances(id) on delete cascade,
  last_id bigint not null default 0);
alter table fa_admin_reads enable row level security;

-- من أُسس قبل هذا الملف: تُعد رسائله مقروءة، حتى لا تظهر كل الرسائل القديمة جديدة
insert into fa_admin_reads (alliance_id, last_id)
  select a.id, coalesce((select max(id) from fa_messages where alliance_id = a.id), 0) from free_alliances a
  on conflict (alliance_id) do nothing;

create or replace function fa_admin_unread(p_al bigint) returns int language sql stable security definer set search_path = public as $$
  select count(*)::int from fa_messages m where m.alliance_id = p_al and m.user_id is not null
    and m.id > coalesce((select last_id from fa_admin_reads where alliance_id = p_al), 0) $$;
revoke execute on function fa_admin_unread(bigint) from public, anon, authenticated;

create or replace function admin_fa_unread() returns int language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then return 0; end if;
  return coalesce((select sum(fa_admin_unread(id)) from free_alliances where dissolved_at is null), 0);
end $$;

create or replace function admin_fa_seen(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  insert into fa_admin_reads (alliance_id, last_id) values (p_id, coalesce((select max(id) from fa_messages where alliance_id = p_id), 0))
    on conflict (alliance_id) do update set last_id = excluded.last_id;
end $$;

create or replace function admin_fa_list() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'on', gs('fa_on') = 1,
    'list', (select coalesce(json_agg(x order by x.dissolved_at desc nulls first, x.created_at desc), '[]'::json) from (
      select a.id, a.name, a.created_at, a.dissolved_at, a.dissolved_note, a.under_since, a.max_members, fa_cap(a.id) cap, fa_count(a.id) count,
        (select username from profiles where id = a.leader_id) leader,
        (select count(*) from campaigns where fa_id = a.id and status = 'won') wins,
        (select count(*) from campaigns where fa_id = a.id and status = 'lost') losses,
        (select count(*) from fa_messages where alliance_id = a.id and user_id is not null) msgs,
        (select max(created_at) from fa_messages where alliance_id = a.id) last_at,
        (select left(m.body, 120) from fa_messages m where m.alliance_id = a.id order by m.id desc limit 1) last_body,
        (select p.username from fa_messages m left join profiles p on p.id = m.user_id where m.alliance_id = a.id order by m.id desc limit 1) last_name,
        fa_admin_unread(a.id) unread,
        (select count(*) from fa_support where alliance_id = a.id and status = 'active') supports,
        (select json_agg(json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code) order by m.joined_at) from fa_members m join profiles p on p.id = m.user_id where m.alliance_id = a.id) members
      from free_alliances a where a.dissolved_at is null or a.dissolved_at > now() - interval '14 days') x));
end $$;

create or replace function admin_fa_detail(p_id bigint) returns json language plpgsql stable security definer set search_path = public as $$
declare a free_alliances;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from free_alliances where id = p_id;
  if not found then raise exception 'التحالف غير موجود'; end if;
  return json_build_object('id', a.id, 'name', a.name, 'leader_id', a.leader_id, 'created_at', a.created_at, 'dissolved_at', a.dissolved_at, 'dissolved_note', a.dissolved_note,
    'unread', fa_admin_unread(a.id), 'max_members', a.max_members, 'cap', fa_cap(a.id), 'default_max', gs('fa_max'), 'under_since', a.under_since,
    'founder', (select username from profiles where id = a.founder_id),
    'members', (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code, 'family', (select name_ar from families where code = p.family_code),
        'leader', p.id = a.leader_id, 'joined_at', m.joined_at, 'seen', p.last_seen, 'power', fa_power(p.id)) order by (p.id = a.leader_id) desc, m.joined_at), '[]'::json)
      from fa_members m join profiles p on p.id = m.user_id where m.alliance_id = a.id),
    'invites', (select coalesce(json_agg(json_build_object('name', p.username, 'kind', i.kind, 'status', i.status, 'at', i.created_at) order by i.id desc), '[]'::json)
      from (select * from fa_invites where alliance_id = a.id order by id desc limit 40) i join profiles p on p.id = i.user_id),
    'aid', (select coalesce(json_agg(json_build_object('kind', x.kind, 'from', (select username from profiles where id = x.from_id), 'to', (select username from profiles where id = x.to_id),
        'text', case when x.kind = 'res' then concat_ws('، ', nullif((x.payload->>'wood')::int, 0) || ' خشب', nullif((x.payload->>'iron')::int, 0) || ' حديد', nullif((x.payload->>'grain')::int, 0) || ' حبوب', nullif((x.payload->>'horses')::int, 0) || ' خيل') else fa_units_text(x.payload) end,
        'power', x.power, 'at', x.created_at) order by x.id desc), '[]'::json)
      from (select * from fa_aid where alliance_id = a.id order by id desc limit 100) x),
    'supports', (select coalesce(json_agg(json_build_object('id', s.id, 'from', (select username from profiles where id = s.from_id), 'to', (select username from profiles where id = s.to_id),
        'units', fa_units_text(s.units), 'status', s.status, 'ends_at', s.ends_at, 'returned', case when s.returned is not null then fa_units_text(s.returned) end, 'reason', s.reason, 'at', s.created_at) order by s.id desc), '[]'::json)
      from (select * from fa_support where alliance_id = a.id order by id desc limit 40) s),
    'camps', (select coalesce(json_agg(json_build_object('castle', c.name_ar, 'status', cp.status, 'at', cp.created_at, 'leader', (select username from profiles where id = cp.leader_id)) order by cp.id desc), '[]'::json)
      from campaigns cp join castles c on c.id = cp.castle_id where cp.fa_id = a.id),
    'chat', (select coalesce(json_agg(json_build_object('id', m.id, 'name', p.username, 'family_code', p.family_code, 'body', m.body, 'at', m.created_at) order by m.id), '[]'::json)
      from (select * from fa_messages where alliance_id = a.id order by id desc limit 300) m left join profiles p on p.id = m.user_id));
end $$;

grant execute on function admin_fa_unread(), admin_fa_seen(bigint), admin_fa_list(), admin_fa_detail(bigint) to authenticated;
select 'تم' as "تنبيهات التحالفات الحرة";
