-- سجل الملوك: كل من جلس على العرش الحديدي، وتاريخ تتويجه، وآخر يوم له، ومدة حكمه
create table if not exists king_reigns (
  id bigserial primary key,
  user_id uuid references profiles(id) on delete set null,
  name text not null,
  gender text,
  family_code text,
  started_at timestamptz not null,
  ended_at timestamptz,
  backfilled boolean not null default false
);
alter table king_reigns enable row level security;

-- بناء السجل القديم من رسائل التتويج وأخبار التتويج (مرة واحدة فقط)
do $$
declare m uuid := maester_id(); e record; cur_king uuid;
begin
  if exists (select 1 from king_reigns) then return; end if;
  select king into cur_king from court_meta where k = 1;

  create temp table _ev (at timestamptz, kind text, uid uuid) on commit drop;
  -- رسائل المايستر للملك الجديد
  insert into _ev select d.created_at, 'start', d.to_id from direct_messages d
   where d.from_id = m and d.body not like '§%' and d.body like '%تُوِّجت%اليوم ملك%على الممالك السبع%';
  -- رسائل المايستر حين خلا العرش
  insert into _ev select d.created_at, 'vacant', null from direct_messages d
   where d.from_id = m and d.body not like '§%' and d.body like '%خلا العرش الحديدي%';
  -- أخبار التتويج المتبقية
  insert into _ev select n.created_at, 'start', p.id from news n
   join profiles p on p.username = (regexp_match(n.body, '^تُوِّجت? (.+) (ملكاً|ملكةً) على الممالك السبع$'))[1]
   where n.body like 'تُوِّج%على الممالك السبع'
     and not exists (select 1 from _ev x where x.kind = 'start' and x.uid = p.id and abs(extract(epoch from x.at - n.created_at)) < 600);
  insert into _ev select n.created_at, 'vacant', null from news n
   where n.body like 'العرش الحديدي شاغر%'
     and not exists (select 1 from _ev x where x.kind = 'vacant' and abs(extract(epoch from x.at - n.created_at)) < 600);

  -- الملك الحالي إن لم يُعثر على تتويجه: من أول راتب عرش له
  if cur_king is not null and not exists (select 1 from _ev where kind = 'start' and uid = cur_king
       and at >= coalesce((select max(at) from _ev where kind = 'start' and uid is distinct from cur_king), '-infinity')) then
    insert into _ev select greatest(coalesce((select min(l.at) from court_salary_log l where l.rank = 1 and l.user_id = cur_king
        and l.at >= coalesce((select max(at) from _ev), '-infinity')), (select crowned_at from court_meta where k = 1), now()),
        coalesce((select max(at) from _ev), '-infinity')), 'start', cur_king;
  end if;

  for e in select * from _ev order by at loop
    -- إغلاق الحكم المفتوح عند أي تتويج جديد أو خلوّ العرش
    if e.kind = 'vacant' or (e.kind = 'start' and not exists (select 1 from king_reigns r where r.ended_at is null and r.user_id = e.uid)) then
      update king_reigns set ended_at = e.at where ended_at is null;
    end if;
    if e.kind = 'start' and not exists (select 1 from king_reigns r where r.ended_at is null and r.user_id = e.uid) then
      insert into king_reigns (user_id, name, gender, family_code, started_at, backfilled)
        select p.id, p.username, p.gender, p.family_code, e.at, true from profiles p where p.id = e.uid;
    end if;
  end loop;
  -- حكم مفتوح لغير الملك الحالي يُغلق
  update king_reigns set ended_at = (select coalesce(crowned_at, now()) from court_meta where k = 1)
   where ended_at is null and user_id is distinct from cur_king;
end $$;

-- التسجيل التلقائي: كل تغيّر في الملك يغلق الحكم السابق ويفتح حكماً جديداً
create or replace function court_meta_reign() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.king is distinct from old.king then
    update king_reigns set ended_at = now() where ended_at is null;
    if new.king is not null then
      insert into king_reigns (user_id, name, gender, family_code, started_at)
        select id, username, gender, family_code, now() from profiles where id = new.king;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists court_meta_reign on court_meta;
create trigger court_meta_reign after update of king on court_meta for each row execute function court_meta_reign();

-- سجل الملوك للمايستر
create or replace function admin_kings() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(json_build_object(
      'n', z.n, 'user_id', z.user_id,
      'name', coalesce(p.username, z.name), 'gender', coalesce(p.gender, z.gender),
      'family_code', coalesce(p.family_code, z.family_code), 'family', f.name_ar,
      'started_at', z.started_at, 'ended_at', z.ended_at, 'now', z.ended_at is null,
      'secs', extract(epoch from coalesce(z.ended_at, now()) - z.started_at)::bigint) order by z.started_at desc)
    from (select r.*, row_number() over (order by r.started_at) n from king_reigns r) z
    left join profiles p on p.id = z.user_id
    left join families f on f.code = coalesce(p.family_code, z.family_code)), '[]'::json);
end $$;
revoke execute on function admin_kings() from public, anon;
grant execute on function admin_kings() to authenticated;
revoke execute on function court_meta_reign() from public, anon, authenticated;

select name as "الملك", to_char(started_at at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI') as "التتويج",
  coalesce(to_char(ended_at at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI'), 'يحكم الآن') as "نهاية الحكم"
from king_reigns order by started_at;
