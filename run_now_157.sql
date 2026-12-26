-- طلبات تغيير العائلة: اللاعب يطلب، والمايستر الأكبر يقبل أو يرفض
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('fchange_fee', 245, 'تغيير العائلة: الرسوم (بالنجوم، 49 = قمر)', 'families', 91, 0, 100000),
  ('fchange_inf_pct', 10, 'تغيير العائلة: نسبة ما يُخصم من النفوذ (لا تُخصم في الطلب الأول)', 'families', 92, 0, 100),
  ('fchange_days', 30, 'تغيير العائلة: الأيام بين كل تغيير وآخر', 'families', 93, 0, 365)
on conflict (key) do nothing;

create table if not exists family_requests (
  id bigserial primary key,
  user_id uuid not null references profiles(id) on delete cascade,
  from_family text, to_family text not null, reason text,
  status text not null default 'pending', note text,
  fee bigint, inf_lost bigint,
  created_at timestamptz not null default now(), decided_at timestamptz);
create index if not exists family_requests_u on family_requests (user_id, id desc);
alter table family_requests enable row level security;

create or replace function fchange_rules(p_user uuid) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'fee', gs('fchange_fee')::bigint, 'days', gs('fchange_days')::int,
    'first', not exists (select 1 from family_requests where user_id = p_user and status = 'approved'),
    'next_at', (select max(decided_at) + make_interval(days => gs('fchange_days')::int) from family_requests where user_id = p_user and status = 'approved')) $$;

create or replace function my_family_request() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'rules', fchange_rules(auth.uid()),
    'treasury', (select treasury_stars from profiles where id = auth.uid()),
    'family', (select family_code from profiles where id = auth.uid()),
    'request', (select json_build_object('id', r.id, 'to_family', r.to_family, 'to_name', f.name_ar, 'status', r.status, 'note', r.note, 'created_at', r.created_at, 'decided_at', r.decided_at)
                from family_requests r left join families f on f.code = r.to_family where r.user_id = auth.uid() order by r.id desc limit 1),
    'families', (select json_agg(json_build_object('code', f.code, 'name', f.name_ar, 'region', f.region, 'full', family_active_count(f.code) >= gs('family_max')) order by f.sort, f.name_ar) from families f)) $$;

create or replace function request_family_change(p_family text, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; r json; f families;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if exists (select 1 from family_requests where user_id = me.id and status = 'pending') then raise exception 'لديك طلب قائم ينتظر قرار المايستر الأكبر'; end if;
  r := fchange_rules(me.id);
  if (r->>'next_at') is not null and (r->>'next_at')::timestamptz > now() then raise exception 'لا تستطيع تغيير عائلتك مرة أخرى قبل %', ar_when((r->>'next_at')::timestamptz); end if;
  select * into f from families where code = p_family;
  if not found then raise exception 'العائلة غير موجودة'; end if;
  if p_family = me.family_code then raise exception 'أنت من هذه العائلة أصلاً'; end if;
  if family_active_count(p_family) >= gs('family_max') then raise exception 'هذه العائلة ممتلئة، اختر عائلة أخرى'; end if;
  if me.treasury_stars < gs('fchange_fee') then raise exception 'لا تكفي خزينتك لرسوم تغيير العائلة'; end if;
  insert into family_requests (user_id, from_family, to_family, reason) values (me.id, me.family_code, p_family, nullif(left(trim(coalesce(p_reason, '')), 600), ''));
end $$;

create or replace function cancel_family_request() returns void
language sql security definer set search_path = public as $$
  update family_requests set status = 'cancelled', decided_at = now() where user_id = auth.uid() and status = 'pending' $$;

create or replace function admin_family_requests() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_agg(x order by (x->>'status') <> 'pending', (x->>'id')::bigint desc), '[]'::json) from (
    select json_build_object('id', r.id, 'user_id', r.user_id, 'name', p.username, 'from_name', fo.name_ar, 'from_family', r.from_family, 'to_name', ft.name_ar, 'to_family', r.to_family,
      'reason', r.reason, 'status', r.status, 'note', r.note, 'fee', coalesce(r.fee, gs('fchange_fee')::bigint), 'inf_lost', r.inf_lost,
      'first', not exists (select 1 from family_requests q where q.user_id = r.user_id and q.status = 'approved' and q.id <> r.id),
      'treasury', p.treasury_stars, 'influence', p.influence, 'full', family_active_count(r.to_family) >= gs('family_max'),
      'created_at', r.created_at, 'decided_at', r.decided_at) x
    from family_requests r join profiles p on p.id = r.user_id left join families fo on fo.code = r.from_family left join families ft on ft.code = r.to_family
    where r.status = 'pending' or r.decided_at > now() - interval '30 days') z);
end $$;

create or replace function admin_family_decide(p_id bigint, p_ok boolean, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare r family_requests; p profiles; v_fee bigint := gs('fchange_fee'); v_lost bigint := 0; first boolean; newname text; tname text; k text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into r from family_requests where id = p_id for update;
  if not found or r.status <> 'pending' then raise exception 'الطلب غير موجود أو حُسم'; end if;
  select * into p from profiles where id = r.user_id for update;
  select name_ar into tname from families where code = r.to_family;
  k := case when p.gender = 'f' then 'كِ' else 'ك' end;
  if not p_ok then
    update family_requests set status = 'rejected', note = nullif(trim(coalesce(p_note, '')), ''), decided_at = now() where id = p_id;
    perform maester_letter(p.id, 'نظر المايستر الأكبر في طلب' || k || ' الانتقال إلى ' || tname || '، ولم يوافق عليه' ||
      case when nullif(trim(coalesce(p_note, '')), '') is not null then '.' || chr(10) || chr(10) || trim(p_note) else '.' end || chr(10) || chr(10) || 'ولم يُخصم من' || k || ' شيء.');
    return;
  end if;
  if p.treasury_stars < v_fee then raise exception 'خزينة اللاعب لا تكفي للرسوم الآن'; end if;
  first := not exists (select 1 from family_requests where user_id = p.id and status = 'approved');
  if not first then v_lost := ceil(p.influence * gs('fchange_inf_pct') / 100); end if;
  update profiles set treasury_stars = treasury_stars - v_fee, influence = greatest(0, influence - v_lost) where id = p.id;
  newname := admin_change_family(p.id, r.to_family);
  update family_requests set status = 'approved', note = nullif(trim(coalesce(p_note, '')), ''), fee = v_fee, inf_lost = v_lost, decided_at = now() where id = p_id;
  perform maester_letter(p.id, 'وافق المايستر الأكبر على طلب' || k || ' الانتقال إلى ' || tname || '، وخُصمت من خزينت' || k || ' رسوم الانتقال: ' || tn_coins(v_fee) ||
    case when v_lost > 0 then '، وخسرت جزءاً من نفوذ' || k else '' end || '.' || chr(10) || chr(10) ||
    'رمز دخول' || k || ' الجديد: ' || (select login_code from profiles where id = p.id) || '، وتجده في ملف' || k || ' متى احتجته.' ||
    case when nullif(trim(coalesce(p_note, '')), '') is not null then chr(10) || chr(10) || trim(p_note) else '' end);
end $$;

grant execute on function my_family_request(), request_family_change(text, text), cancel_family_request(), admin_family_requests(), admin_family_decide(bigint, boolean, text) to authenticated;

-- تنبيه المايستر بالطلبات القائمة
do $$
declare d text := pg_get_functiondef('public.admin_chat_new()'::regprocedure);
begin
  if position('''famreq''' in d) = 0 then
    d := replace(d, '''tknight'', (select count(*)', '''famreq'', (select count(*) from family_requests where status = ''pending''),' || chr(10) || '    ''tknight'', (select count(*)');
    execute d;
  end if;
end $$;
select 'تم' as "طلبات تغيير العائلة";
