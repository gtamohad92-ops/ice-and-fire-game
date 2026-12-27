-- تنظيف طلبات تغيير العائلة: إن تغيّرت عائلة اللاعب بعد طلبه (نقلته يدوياً) يُغلق طلبه تلقائياً
update family_requests r set status = 'manual', note = 'نقله المايستر يدوياً', decided_at = now()
from profiles p where p.id = r.user_id and r.status = 'pending' and p.family_code is distinct from r.from_family;

create or replace function family_req_autoclose() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.family_code is distinct from old.family_code then
    update family_requests set status = 'manual', note = 'نقله المايستر يدوياً', decided_at = now()
    where user_id = new.id and status = 'pending';
  end if;
  return new;
end $$;
drop trigger if exists trg_family_req_autoclose on profiles;
create trigger trg_family_req_autoclose after update of family_code on profiles for each row execute function family_req_autoclose();
select 'تم' as "تنظيف الطلبات", (select count(*) from family_requests where status = 'pending') as "طلبات تنتظر قرارك الآن";
