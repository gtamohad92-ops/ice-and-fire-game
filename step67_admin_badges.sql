-- تنبيهات لوحة المايستر: تقارير جديدة لم يطّلع عليها
create table if not exists admin_seen (k text primary key, seen_at timestamptz not null default now());
alter table admin_seen enable row level security;
insert into admin_seen (k) values ('b'), ('t'), ('s') on conflict do nothing;

create or replace function admin_report_counts() returns json
language plpgsql stable security definer set search_path = public as $$
declare sb timestamptz; st timestamptz; ss timestamptz; m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select seen_at into sb from admin_seen where k = 'b';
  select seen_at into st from admin_seen where k = 't';
  select seen_at into ss from admin_seen where k = 's';
  return json_build_object(
    'b', (select count(*) from battles where created_at > coalesce(sb, now())),
    't', (select count(*) from threat_letters where created_at > coalesce(st, now())),
    's', (select count(*) from spy_missions where created_at > coalesce(ss, now())),
    'mail', (select count(*) from direct_messages where to_id = m and read_at is null),
    'camps', (select count(*) from campaigns where status = 'gathering'));
end $$;

create or replace function admin_mark_reports_seen(p_tab text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_tab not in ('b','t','s') then return; end if;
  insert into admin_seen (k, seen_at) values (p_tab, now()) on conflict (k) do update set seen_at = now();
end $$;
grant execute on function admin_report_counts(), admin_mark_reports_seen(text) to authenticated;
select 'تم' as "تنبيهات لوحة المايستر";
