-- الخطوة 7: تنبيه للمايستر عند انضمام لاعب جديد

create table if not exists admin_alerts (
  id bigserial primary key,
  player_id uuid references profiles(id) on delete set null,
  player_name text not null,
  family text,
  region text,
  login_code text,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);
alter table admin_alerts enable row level security;
drop policy if exists "maester reads alerts" on admin_alerts;
create policy "maester reads alerts" on admin_alerts for select using (is_admin());
grant select on admin_alerts to authenticated;

create or replace function alert_new_player() returns trigger
language plpgsql security definer set search_path = public as $$
declare fam families;
begin
  if new.is_admin then return new; end if;
  select * into fam from families where code = new.family_code;
  insert into admin_alerts (player_id, player_name, family, region, login_code)
  values (new.id, new.username, fam.name_ar, fam.region, new.login_code);
  return new;
end $$;

drop trigger if exists trg_alert_new_player on profiles;
create trigger trg_alert_new_player after insert on profiles
for each row execute function alert_new_player();

create or replace function mark_alerts_read() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update admin_alerts set is_read = true where not is_read;
end $$;
grant execute on function mark_alerts_read() to authenticated;
