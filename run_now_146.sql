-- 1) سجل دائم لكل تغيير في خزائن اللاعبين، مع سببه
create table if not exists treasury_log (id bigserial primary key, user_id uuid not null, old_v bigint, new_v bigint, delta bigint, src text, at timestamptz not null default now());
create index if not exists treasury_log_u on treasury_log (user_id, at desc);
alter table treasury_log enable row level security;
create or replace function treasury_log_trg() returns trigger language plpgsql security definer set search_path = public as $$
declare q text := current_query(); s text;
begin
  if new.treasury_stars is distinct from old.treasury_stars then
    s := substring(q from '(?i)(?:select|perform)\s+(?:\*\s+from\s+)?"?(?:public"?\.)?"?([a-z_]+)"?\s*\(');
    insert into treasury_log (user_id, old_v, new_v, delta, src) values (new.id, old.treasury_stars, new.treasury_stars, new.treasury_stars - old.treasury_stars, coalesce(s, left(q, 120)));
  end if;
  return new;
end $$;
drop trigger if exists treasury_log on profiles;
create trigger treasury_log after update of treasury_stars on profiles for each row execute function treasury_log_trg();

-- 2) فحص حالة عمار بلاكفاير الآن
select 'سعر رامي النشاب' as "البند", price_stars || ' نجمة = ' || coalesce(tn_coins(price_stars), '0') as "النتيجة" from units where code = 'crossbowmen'
union all select 'رماة النشاب عند عمار', coalesce((select quantity::text from armies a join profiles p on p.id = a.user_id where p.username = 'عمار بلاكفاير' and a.unit = 'crossbowmen'), '0')
union all select 'خزينته الآن', (select treasury_stars || ' نجمة = ' || coalesce(tn_coins(treasury_stars), '0') from profiles where username = 'عمار بلاكفاير')
union all select 'تخفيض الخزانة الآن', coalesce((select percent || '%' from active_sale()), 'لا يوجد')
union all select 'الشتاء الآن', case when winter_active() then 'نعم' else 'لا' end;
