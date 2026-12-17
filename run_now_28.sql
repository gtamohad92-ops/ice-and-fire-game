-- شغّل هذا الملف كاملاً مرة واحدة (تبادل الموارد بين اللاعبين)
-- الخطوة 34: يرسل اللاعب موارد إلى لاعب بينهما محادثة مفتوحة، بحد يومي للمرسل وللمستقبل
-- الحد اليومي (بتوقيت مسقط): 10 خشب، 10 حبوب، 5 حديد، 1 حصان

create table if not exists resource_gifts (
  id bigserial primary key,
  from_id uuid not null references profiles(id) on delete cascade,
  to_id uuid not null references profiles(id) on delete cascade,
  wood int not null default 0, iron int not null default 0, grain int not null default 0, horses int not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists resource_gifts_from on resource_gifts(from_id, created_at);
create index if not exists resource_gifts_to on resource_gifts(to_id, created_at);
alter table resource_gifts enable row level security;
revoke all on resource_gifts from anon, authenticated;

create or replace function gift_caps() returns jsonb
language sql immutable as $$ select '{"wood":10,"iron":5,"grain":10,"horses":1}'::jsonb $$;

-- ما تبقى اليوم: المرسل (sent) أو المستقبل (got)
create or replace function gift_used(p_user uuid, p_sent boolean) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('wood', coalesce(sum(wood),0), 'iron', coalesce(sum(iron),0), 'grain', coalesce(sum(grain),0), 'horses', coalesce(sum(horses),0))
  from resource_gifts
  where (case when p_sent then from_id else to_id end) = p_user
    and created_at >= (date_trunc('day', now() at time zone 'Asia/Muscat') at time zone 'Asia/Muscat')
$$;
revoke execute on function gift_used(uuid, boolean) from public, anon, authenticated;

create or replace function gift_state(p_to uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare caps jsonb := gift_caps(); s jsonb; g jsonb; r player_resources;
begin
  if auth.uid() is null then raise exception 'غير مسموح'; end if;
  s := gift_used(auth.uid(), true); g := gift_used(p_to, false);
  select * into r from player_resources where user_id = auth.uid();
  return json_build_object(
    'open', contact_state(auth.uid(), p_to) = 'open',
    'have', json_build_object('wood', coalesce(r.wood,0), 'iron', coalesce(r.iron,0), 'grain', coalesce(r.grain,0), 'horses', coalesce(r.horses,0)),
    'left', json_build_object(
      'wood',   least((caps->>'wood')::int   - (s->>'wood')::int,   (caps->>'wood')::int   - (g->>'wood')::int),
      'iron',   least((caps->>'iron')::int   - (s->>'iron')::int,   (caps->>'iron')::int   - (g->>'iron')::int),
      'grain',  least((caps->>'grain')::int  - (s->>'grain')::int,  (caps->>'grain')::int  - (g->>'grain')::int),
      'horses', least((caps->>'horses')::int - (s->>'horses')::int, (caps->>'horses')::int - (g->>'horses')::int)),
    'caps', caps);
end $$;
grant execute on function gift_state(uuid) to authenticated;

create or replace function send_resources(p_to uuid, p_wood int, p_iron int, p_grain int, p_horses int) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; caps jsonb := gift_caps(); s jsonb; g jsonb; r player_resources; k text; q int; parts text[] := '{}';
  names jsonb := '{"wood":"الخشب","iron":"الحديد","grain":"الحبوب","horses":"الخيول"}';
  amt jsonb := jsonb_build_object('wood', greatest(coalesce(p_wood,0),0), 'iron', greatest(coalesce(p_iron,0),0),
                                  'grain', greatest(coalesce(p_grain,0),0), 'horses', greatest(coalesce(p_horses,0),0));
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  if p_to = auth.uid() then raise exception 'لا يمكنك الإرسال لنفسك'; end if;
  if not exists (select 1 from profiles where id = p_to and not is_admin and not banned) then raise exception 'اللاعب غير موجود'; end if;
  if contact_state(auth.uid(), p_to) <> 'open' then raise exception 'ترسل الموارد فقط لمن بينك وبينه محادثة مقبولة'; end if;
  if (amt->>'wood')::int + (amt->>'iron')::int + (amt->>'grain')::int + (amt->>'horses')::int = 0 then raise exception 'اختر كمية لإرسالها'; end if;
  perform pg_advisory_xact_lock(hashtext('gift:' || auth.uid()::text));
  perform pg_advisory_xact_lock(hashtext('giftto:' || p_to::text));
  s := gift_used(auth.uid(), true); g := gift_used(p_to, false);
  select * into r from player_resources where user_id = auth.uid() for update;
  foreach k in array array['wood','iron','grain','horses'] loop
    q := (amt->>k)::int;
    if q = 0 then continue; end if;
    if q > coalesce((to_jsonb(r)->>k)::int, 0) then raise exception 'لا تملك ما يكفي من %', names->>k; end if;
    if (s->>k)::int + q > (caps->>k)::int then raise exception 'تجاوزت حدك اليومي من % (% في اليوم)', names->>k, caps->>k; end if;
    if (g->>k)::int + q > (caps->>k)::int then raise exception 'هذا اللاعب بلغ حد ما يستقبله اليوم من %', names->>k; end if;
    parts := parts || (q::text || ' ' || (names->>k));
  end loop;
  update player_resources set wood = wood - (amt->>'wood')::int, iron = iron - (amt->>'iron')::int,
    grain = grain - (amt->>'grain')::int, horses = horses - (amt->>'horses')::int where user_id = auth.uid();
  perform add_resources(p_to, (amt->>'wood')::int, (amt->>'iron')::int, (amt->>'grain')::int, (amt->>'horses')::int);
  insert into resource_gifts (from_id, to_id, wood, iron, grain, horses)
    values (auth.uid(), p_to, (amt->>'wood')::int, (amt->>'iron')::int, (amt->>'grain')::int, (amt->>'horses')::int);
  insert into direct_messages (from_id, to_id, body) values (auth.uid(), p_to, '§gift:' || amt::text);
end $$;
grant execute on function send_resources(uuid, int, int, int, int) to authenticated;

select 'تم تجهيز تبادل الموارد' as "النتيجة";
