-- 1) اللاعب الجديد لا يرى الرسائل الجماعية التي أُرسلت قبل تسجيله
drop policy if exists "players read messages" on messages;
create policy "players read messages" on messages for select using (
  auth.uid() is not null and (
    is_admin()
    or coalesce(sender, 'maester') not in ('maester', 'gold', 'bank', 'tourney')
    or created_at >= (select p.created_at - interval '5 minutes' from profiles p where p.id = auth.uid())));

-- 2) تنبيهات المايستر بالمحادثات الجديدة بين اللاعبين ورسائل التحالفات
insert into admin_seen (k, seen_at) values ('chat_base', now()) on conflict (k) do nothing;
create index if not exists dm_created on direct_messages (created_at desc);
create index if not exists am_created on alliance_messages (created_at desc);

create or replace function admin_chat_new() returns json
language plpgsql stable security definer set search_path = public as $$
declare base timestamptz; m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select seen_at into base from admin_seen where k = 'chat_base';
  base := coalesce(base, now());
  return json_build_object(
    'threads', (select coalesce(json_agg(json_build_object('a', x.a, 'b', x.b, 'n', x.n)), '[]'::json) from (
      select least(d.from_id, d.to_id) a, greatest(d.from_id, d.to_id) b, count(*) n
      from direct_messages d left join admin_seen s on s.k = 'dm:' || least(d.from_id, d.to_id) || ':' || greatest(d.from_id, d.to_id)
      where d.created_at > base and d.created_at > coalesce(s.seen_at, base) and (m is null or (d.from_id <> m and d.to_id <> m))
      group by 1, 2) x),
    'allies', (select coalesce(json_agg(json_build_object('family_code', y.f, 'n', y.n)), '[]'::json) from (
      select a.family_code f, count(*) n from alliance_messages a left join admin_seen s on s.k = 'ally:' || a.family_code
      where a.created_at > base and a.created_at > coalesce(s.seen_at, base) and a.user_id is not null
      group by 1) y));
end $$;

create or replace function admin_chat_seen(p_kind text, p_a text, p_b text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_k text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_kind = 'dm' then v_k := 'dm:' || least(p_a::uuid, p_b::uuid) || ':' || greatest(p_a::uuid, p_b::uuid);
  elsif p_kind = 'ally' then v_k := 'ally:' || p_a;
  elsif p_kind = 'all' then
    insert into admin_seen (k, seen_at) values ('chat_base', now()) on conflict (k) do update set seen_at = now();
    delete from admin_seen where k like 'dm:%' or k like 'ally:%';
    return;
  else raise exception 'غير معروف'; end if;
  insert into admin_seen (k, seen_at) values (v_k, now()) on conflict (k) do update set seen_at = now();
end $$;
grant execute on function admin_chat_new(), admin_chat_seen(text, text, text) to authenticated;
select 'تم' as "الرسائل والتنبيهات";
