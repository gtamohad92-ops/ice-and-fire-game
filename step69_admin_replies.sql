-- ردود اللاعبين على ردود المايستر في المقالات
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
    'camps', (select count(*) from campaigns where status = 'gathering'),
    'cmts', (select count(*) from comment_notifs where user_id = auth.uid() and not seen));
end $$;

select 'تم' as "ردود اللاعبين";
