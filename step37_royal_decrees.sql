-- شغّل هذا الملف كاملاً مرة واحدة (المراسيم الملكية)
-- الخطوة 37: صاحب لقب «ملك الممالك السبع» يصدر مرسوماً واحداً في الأسبوع.
-- المرسوم يُعرض على المجلس الصغير (ألقاب البلاط من 2 إلى 9) مدة 12 ساعة؛ إن رفضته أغلبيتهم سقط.
-- الأوامر إيجابية فقط: خطاب، هدنة الملك (منطقة)، عطية الملك (من خزينته)، موضوع الملك. ومدة الأثر 24 ساعة.

create table if not exists royal_decrees (
  id bigserial primary key,
  king_id uuid not null references profiles(id) on delete cascade,
  king_name text not null,
  kind text not null check (kind in ('speech','truce','gift','topic')),
  body text not null,
  region text, family_code text, per_player_stars bigint, topic text,
  status text not null default 'pending' check (status in ('pending','active','done','rejected','cancelled')),
  council_size int not null default 0,
  created_at timestamptz not null default now(),
  votes_until timestamptz not null default now() + interval '12 hours',
  starts_at timestamptz, ends_at timestamptz, note text
);
create table if not exists decree_votes (
  decree_id bigint references royal_decrees(id) on delete cascade,
  user_id uuid references profiles(id) on delete cascade,
  approve boolean not null, created_at timestamptz not null default now(),
  primary key (decree_id, user_id)
);
alter table royal_decrees enable row level security;
alter table decree_votes enable row level security;
revoke all on royal_decrees, decree_votes from anon, authenticated;

alter table articles add column if not exists royal_topic boolean not null default false;
grant insert (royal_topic) on articles to authenticated;

-- من الملك؟ ومن المجلس الصغير؟
create or replace function court_rank(p_id uuid) returns int
language sql stable security definer set search_path = public as $$
  select t.rank from player_honors() h join titles t on h.court in (t.title_m, t.title_f) where h.id = p_id limit 1
$$;
create or replace function current_king() returns uuid
language sql stable security definer set search_path = public as $$
  select h.id from player_honors() h join titles t on h.court in (t.title_m, t.title_f) where t.rank = 1 limit 1
$$;
create or replace function council_ids() returns setof uuid
language sql stable security definer set search_path = public as $$
  select h.id from player_honors() h join titles t on h.court in (t.title_m, t.title_f) where t.rank between 2 and 9
$$;

-- تفعيل المرسوم بعد مرور التصويت
create or replace function enact_decree(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare d royal_decrees; n int; cost bigint; head text; line text; fam text;
begin
  select * into d from royal_decrees where id = p_id for update;
  if d.status <> 'pending' then return; end if;
  if current_king() is distinct from d.king_id then
    update royal_decrees set status = 'cancelled', note = 'فقد الملك لقبه قبل نفاذ المرسوم' where id = p_id; return;
  end if;
  if d.kind = 'gift' then
    select count(*) into n from profiles where not is_admin and not banned and id <> d.king_id and (d.family_code is null or family_code = d.family_code);
    cost := d.per_player_stars * n;
    if n = 0 or (select treasury_stars from profiles where id = d.king_id) < cost then
      update royal_decrees set status = 'rejected', note = 'خزينة الملك لا تكفي للعطية' where id = p_id; return;
    end if;
    update profiles set treasury_stars = treasury_stars - cost where id = d.king_id;
    update profiles set treasury_stars = treasury_stars + d.per_player_stars
      where not is_admin and not banned and id <> d.king_id and (d.family_code is null or family_code = d.family_code);
  end if;
  update royal_decrees set status = 'active', starts_at = now(), ends_at = now() + interval '24 hours' where id = p_id;
  select name_ar into fam from families where code = d.family_code;
  line := case d.kind
    when 'truce' then 'هدنة الملك: لا هجوم على قلاع ' || d.region || ' مدة يوم كامل.'
    when 'gift' then 'عطية الملك: من خزينة الملك إلى كل ' || coalesce('فرد من ' || fam, 'لاعب في الممالك السبع') || '.'
    when 'topic' then 'موضوع الملك: «' || d.topic || '». من كتب فيه خلال يوم نال رضا الملك.'
    else null end;
  insert into messages (title, body, sender) values ('مرسوم ملكي',
    '§decree:' || d.id || chr(10) || d.body || coalesce(chr(10) || '§order:' || line, ''), 'king');
  insert into news (body, kind) values ('مرسوم من ' || d.king_name || (case d.kind when 'truce' then ': هدنة على ' || d.region when 'gift' then ': عطية الملك' when 'topic' then ': موضوع الملك' else '' end), 'maester');
end $$;
revoke execute on function enact_decree(bigint) from public, anon, authenticated;

-- حسم المراسيم المعلّقة وإنهاء النافذة
create or replace function resolve_decrees() returns void
language plpgsql security definer set search_path = public as $$
declare d royal_decrees; yes int; no int;
begin
  update royal_decrees set status = 'done' where status = 'active' and ends_at <= now();
  for d in select * from royal_decrees where status = 'pending' order by id for update skip locked loop
    select count(*) filter (where approve), count(*) filter (where not approve) into yes, no from decree_votes where decree_id = d.id;
    if d.council_size > 0 and no * 2 > d.council_size then
      update royal_decrees set status = 'rejected', note = 'رفضه المجلس الصغير' where id = d.id;
    elsif d.council_size > 0 and yes * 2 > d.council_size then
      perform enact_decree(d.id);
    elsif d.votes_until <= now() then
      perform enact_decree(d.id);
    end if;
  end loop;
end $$;
revoke execute on function resolve_decrees() from public, anon, authenticated;

-- حالتي في البلاط
create or replace function my_court() returns json
language plpgsql security definer set search_path = public as $$
declare k uuid; r int; last royal_decrees; nxt timestamptz;
begin
  if auth.uid() is null then return null; end if;
  perform resolve_decrees();
  k := current_king(); r := court_rank(auth.uid());
  select * into last from royal_decrees where status <> 'cancelled' order by created_at desc limit 1;
  nxt := case when last.id is null then now() else greatest(now(), last.created_at + interval '7 days') end;
  return json_build_object(
    'king', k = auth.uid(), 'council', coalesce(r between 2 and 9, false),
    'can_decree', k = auth.uid() and nxt <= now() and not exists (select 1 from royal_decrees where status in ('pending','active')),
    'next_at', nxt, 'players', (select count(*) from profiles where not is_admin and not banned and id <> auth.uid()),
    'treasury', (select treasury_stars from profiles where id = auth.uid()));
end $$;
grant execute on function my_court() to authenticated;

create or replace function propose_decree(p_kind text, p_body text, p_region text, p_family text, p_per_player_stag int, p_topic text) returns bigint
language plpgsql security definer set search_path = public as $$
declare me profiles; c json; new_id bigint; csize int; b text := trim(coalesce(p_body,''));
begin
  select * into me from profiles where id = auth.uid();
  if current_king() is distinct from auth.uid() then raise exception 'المراسيم للملك وحده'; end if;
  c := my_court();
  if not (c->>'can_decree')::boolean then raise exception 'لا يُصدر الملك إلا مرسوماً واحداً في الأسبوع'; end if;
  if p_kind not in ('speech','truce','gift','topic') then raise exception 'نوع المرسوم غير معروف'; end if;
  if char_length(b) < 10 or char_length(b) > 1000 then raise exception 'نص المرسوم من 10 إلى 1000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(b)) > 0) or
     exists (select 1 from banned_words w where position(w.word in lower(coalesce(p_topic,''))) > 0) then
    raise exception 'المرسوم يحتوي على ألفاظ غير لائقة';
  end if;
  if p_kind = 'truce' and not exists (select 1 from castles where region = p_region) then raise exception 'اختر منطقة'; end if;
  if p_kind = 'gift' then
    if coalesce(p_per_player_stag,0) < 1 or p_per_player_stag > 70 then raise exception 'العطية من 1 إلى 70 أيلاً لكل لاعب'; end if;
    if p_family is not null and not exists (select 1 from families where code = p_family) then raise exception 'العائلة غير موجودة'; end if;
  end if;
  if p_kind = 'topic' and char_length(trim(coalesce(p_topic,''))) not between 3 and 120 then raise exception 'عنوان الموضوع من 3 إلى 120 حرفاً'; end if;
  select count(*) into csize from council_ids();
  insert into royal_decrees (king_id, king_name, kind, body, region, family_code, per_player_stars, topic, council_size)
    values (auth.uid(), me.username, p_kind, b,
      case when p_kind = 'truce' then p_region end,
      case when p_kind = 'gift' then p_family end,
      case when p_kind = 'gift' then p_per_player_stag * 7 end,
      case when p_kind = 'topic' then trim(p_topic) end, csize)
    returning royal_decrees.id into new_id;
  if csize = 0 then perform enact_decree(new_id); end if;
  return new_id;
end $$;
grant execute on function propose_decree(text, text, text, text, int, text) to authenticated;

-- ما يراه اللاعب: المراسيم المعلّقة (للمجلس والملك) والنافذة
create or replace function decrees_for_me() returns json
language plpgsql security definer set search_path = public as $$
declare council boolean; king uuid;
begin
  if auth.uid() is null then return '[]'::json; end if;
  perform resolve_decrees();
  council := auth.uid() in (select council_ids()); king := current_king();
  return coalesce((select json_agg(x order by x.created_at desc) from (
    select d.id, d.kind, d.body, d.region, d.family_code, f.name_ar as family, d.per_player_stars, d.topic, d.status, d.king_name,
           d.created_at, d.votes_until, d.ends_at, d.note, d.council_size,
           (select approve from decree_votes v where v.decree_id = d.id and v.user_id = auth.uid()) as my_vote,
           (select count(*) from decree_votes v where v.decree_id = d.id and v.approve) as yes,
           (select count(*) from decree_votes v where v.decree_id = d.id and not v.approve) as no,
           d.king_id = auth.uid() as mine, kp.family_code as king_family, kf.name_ar as king_family_name, kp.gender as king_gender
    from royal_decrees d left join families f on f.code = d.family_code
    left join profiles kp on kp.id = d.king_id left join families kf on kf.code = kp.family_code
    where d.created_at > now() - interval '120 days'
      and (d.status in ('active','done') or (d.status = 'pending' and (council or d.king_id = auth.uid())) or d.king_id = auth.uid())
  ) x), '[]'::json);
end $$;
grant execute on function decrees_for_me() to authenticated;

create or replace function vote_decree(p_id bigint, p_approve boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() not in (select council_ids()) then raise exception 'التصويت لأعضاء المجلس الصغير'; end if;
  if not exists (select 1 from royal_decrees where id = p_id and status = 'pending' and votes_until > now()) then raise exception 'انتهى التصويت على هذا المرسوم'; end if;
  insert into decree_votes (decree_id, user_id, approve) values (p_id, auth.uid(), p_approve)
    on conflict (decree_id, user_id) do update set approve = excluded.approve, created_at = now();
  perform resolve_decrees();
end $$;
grant execute on function vote_decree(bigint, boolean) to authenticated;

-- المرسوم النافذ الآن (للجميع: الهدنة وموضوع الملك)
create or replace function active_decree() returns json
language sql stable security definer set search_path = public as $$
  select row_to_json(x) from (select id, kind, region, topic, ends_at, king_name from royal_decrees
    where status = 'active' and now() between starts_at and ends_at order by id desc limit 1) x
$$;
grant execute on function active_decree() to authenticated;

-- المايستر
create or replace function decrees_admin() returns setof royal_decrees
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select * from royal_decrees order by created_at desc limit 20;
end $$;
grant execute on function decrees_admin() to authenticated;

create or replace function cancel_decree(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update royal_decrees set status = 'cancelled', note = 'ألغاه المايستر الأكبر', ends_at = least(coalesce(ends_at, now()), now())
    where id = p_id and status in ('pending','active');
  if not found then raise exception 'لا يمكن إلغاء هذا المرسوم'; end if;
end $$;
grant execute on function cancel_decree(bigint) to authenticated;

-- هدنة الملك: تمنع الهجوم على قلاع المنطقة
do $$ begin
  if not exists (select 1 from pg_proc where proname = 'attack_castle_core') then
    alter function attack_castle(integer) rename to attack_castle_core;
  end if;
end $$;
revoke execute on function attack_castle_core(integer) from public, anon, authenticated;
create or replace function attack_castle(p_castle integer) returns json
language plpgsql security definer set search_path = public as $$
declare rg text; d json;
begin
  select region into rg from castles where id = p_castle;
  d := active_decree();
  if d is not null and d->>'kind' = 'truce' and d->>'region' = rg then
    raise exception 'هدنة الملك سارية على قلاع %، فلا هجوم حتى تنتهي', rg;
  end if;
  return attack_castle_core(p_castle);
end $$;
grant execute on function attack_castle(integer) to authenticated;

-- موضوع الملك: إضافة على مكافأة المقال
create or replace function articles_royal_bonus() returns trigger
language plpgsql security definer set search_path = public as $$
declare d json;
begin
  if new.royal_topic then
    d := active_decree();
    if d is null or d->>'kind' <> 'topic' then new.royal_topic := false;
    elsif new.reward_stars > 0 then
      new.reward_stars := new.reward_stars + 49; new.influence_total := new.influence_total + 5;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_articles_royal_bonus on articles;
create trigger trg_articles_royal_bonus before insert on articles for each row execute function articles_royal_bonus();

-- يُحسم مع الأحداث التلقائية
create or replace function auto_events() returns void
language plpgsql security definer set search_path = public as $$
declare s record; m record; w record; rg text;
begin
  if auth.uid() is null then return; end if;
  perform resolve_watch_call();
  perform resolve_threats();
  perform resolve_decrees();
  select * into s from next_sale_slot();
  if s.slot is not null and now() >= s.starts and not winter_active() then
    perform do_launch_sale(s.slot, s.pct, s.days, s.ends, null);
  end if;
  select * into m from next_merchant_week();
  if now() >= m.starts then perform do_launch_merchant(m.week, m.ends); end if;
  select * into w from next_watch_cycle();
  if now() >= w.starts then perform do_launch_watch(w.month, w.ends); end if;
  for rg in select region from threat_schedule where next_at <= now() for update skip locked loop
    perform start_threat(rg);
  end loop;
end $$;
grant execute on function auto_events() to authenticated;

select 'تم تجهيز المراسيم الملكية' as "النتيجة";
