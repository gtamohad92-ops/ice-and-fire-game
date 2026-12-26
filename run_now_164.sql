-- يد الملك: يعيّنه الملك بنفسه، ويسقط بسقوط الملك. وبقية مقاعد المجلس للكتّاب كما هي
create table if not exists king_hand (k int primary key default 1, king uuid, hand uuid, at timestamptz default now());
alter table king_hand enable row level security;
insert into king_hand (k) values (1) on conflict do nothing;

create or replace function apply_king_hand() returns void
language plpgsql security definer set search_path = public as $$
declare kid uuid := king_id(); h uuid;
begin
  if kid is null then return; end if;
  select hand into h from king_hand where k = 1 and king = kid;
  if h is null or h = kid or not exists (select 1 from profiles where id = h and not banned and not is_admin) then return; end if;
  if exists (select 1 from court_snapshot where id = h and rk = 2) then return; end if;
  delete from court_snapshot where id = h;
  update court_snapshot set rk = rk + 1 where rk >= 2;
  delete from court_snapshot where rk > 12;
  insert into court_snapshot (id, rk, influence) select h, 2, influence from profiles where id = h;
end $$;

create or replace function king_hand_info() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('king', king_id() = auth.uid(),
    'hand', (select json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code) from king_hand h join profiles p on p.id = h.hand where h.k = 1 and h.king = king_id())) $$;

create or replace function king_set_hand(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare kid uuid := king_id(); kp profiles; u profiles; oldh uuid;
begin
  if kid is null or kid <> auth.uid() then raise exception 'تعيين يد الملك للملك وحده'; end if;
  select * into kp from profiles where id = kid;
  select hand into oldh from king_hand where king_hand.k = 1 and king = kid;
  if p_user is null then
    if oldh is null then raise exception 'لا يد لك الآن'; end if;
    update king_hand set hand = null, at = now() where king_hand.k = 1;
    if exists (select 1 from court_snapshot where id = oldh and rk = 2) then
      delete from court_snapshot where id = oldh;
      update court_snapshot set rk = rk - 1 where rk > 2;
    end if;
    perform maester_letter(oldh, 'أعفاك الملك ' || kp.username || ' من منصب يد الملك.');
    insert into news (body, kind) values ('أعفى الملك ' || kp.username || ' يده من منصبه', 'maester');
    return;
  end if;
  select * into u from profiles where id = p_user;
  if not found or u.banned or u.is_admin then raise exception 'اللاعب غير موجود'; end if;
  if u.id = kid then raise exception 'لا تستطيع تعيين نفسك'; end if;
  if oldh = u.id then raise exception 'هو يدك بالفعل'; end if;
  update king_hand set king = kid, hand = u.id, at = now() where king_hand.k = 1;
  perform apply_king_hand();
  if oldh is not null then perform maester_letter(oldh, 'أعفاك الملك ' || kp.username || ' من منصب يد الملك، وعيّن ' || u.username || ' مكانك.'); end if;
  perform maester_letter(u.id, 'عيّن' || case when kp.gender = 'f' then 'تك الملكة ' else 'ك الملك ' end || kp.username ||
    case when u.gender = 'f' then ' يداً له، فصرتِ أعلى مقام في البلاط بعد العرش، ومقعدكِ في المجلس الصغير.' else ' يداً له، فصرتَ أعلى مقام في البلاط بعد العرش، ومقعدك في المجلس الصغير.' end ||
    ' ويبقى المنصب لك ما بقي الملك على العرش.');
  insert into news (body, kind) values ('عيّن الملك ' || kp.username || ' ' || u.username || ' يداً له', 'maester');
end $$;
grant execute on function king_hand_info(), king_set_hand(uuid) to authenticated;

-- crown_court: يُطبّق يد الملك بعد توزيع المقاعد، وتُحذف كلمة سيدي/سيدتي من رسائل العرش
do $$
declare d text := pg_get_functiondef('public.crown_court(boolean)'::regprocedure); n text;
begin
  n := d;
  if position('apply_king_hand' in n) = 0 then
    n := replace(n, '  perform refresh_region_lords();', '  perform apply_king_hand();' || chr(10) || '  perform refresh_region_lords();');
  end if;
  n := replace(replace(n, '''سيدتي، ', ''''), '''سيدي، ', '''');
  if position('apply_king_hand' in n) = 0 then raise exception 'لم يُعثر على موضع التعديل في crown_court'; end if;
  if n <> d then execute n; end if;
end $$;
select 'تم' as "يد الملك";
