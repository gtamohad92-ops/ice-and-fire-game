-- رسائل البطولة تصل من «قيّم المباريات»، وتقرير لكل بطولة يصل المايستر
create table if not exists tourney_letters (id bigserial primary key, user_id uuid references profiles(id) on delete cascade,
  tourney_id bigint, title text not null, body text not null, created_at timestamptz not null default now(), seen boolean not null default false);
create index if not exists tnl_user on tourney_letters (user_id, id desc);
alter table tourney_letters enable row level security;

create or replace function tn_letter(p_to uuid, p_body text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_to is not null then insert into tourney_letters (user_id, title, body) values (p_to, 'بطولة الفرسان', p_body); end if;
end $$;

create or replace function tn_report(p_t bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t tourneys; n int; b text; r record; mx int; pz text;
begin
  select * into t from tourneys where id = p_t;
  if not found then return; end if;
  select count(*) into n from tourney_entries where tourney_id = t.id;
  if t.status = 'cancelled' then
    b := 'أُلغيت بطولة الفرسان المقررة في ' || to_char(t.starts_at at time zone 'Asia/Muscat', 'YYYY-MM-DD') || ' لأن عدد المشاركين ' || n
      || ' وأقل عدد لإقامتها ' || gs('tourney_min') || '. ورُدّت الرسوم إلى من سجّل.';
    insert into tourney_letters (user_id, tourney_id, title, body) values (null, t.id, 'أُلغيت بطولة الفرسان', b);
    return;
  end if;
  select max(round) into mx from tourney_matches where tourney_id = t.id;
  b := 'المشاركون: ' || n || E'\nالجائزة: ' || t.pot || ' نجمة (منها ' || t.crown_add || ' من الخزينة)' || E'\n';
  for r in select e.place, e.prize, p.username, k.name kn from tourney_entries e join profiles p on p.id = e.user_id
      left join tknights k on k.user_id = e.user_id where e.tourney_id = t.id and e.place is not null order by e.place loop
    b := b || E'\n' || case r.place when 1 then 'البطل' when 2 then 'الثاني' else 'نصف النهائي' end || ': '
      || coalesce(r.kn || ' - ', '') || r.username || case when r.prize > 0 then ' · ' || r.prize || ' نجمة' else '' end;
  end loop;
  b := b || E'\n\nالمبارزات:';
  for r in select m.round, pa.username an, pb.username bn, ka.name ak, kb.name bk, m.sa, m.sb, m.winner = m.a aw
      from tourney_matches m left join profiles pa on pa.id = m.a left join profiles pb on pb.id = m.b
      left join tknights ka on ka.user_id = m.a left join tknights kb on kb.user_id = m.b
      where m.tourney_id = t.id order by m.round, m.slot loop
    continue when r.an is null or r.bn is null;
    b := b || E'\n' || case when r.round = mx then 'المبارزة الأخيرة' when r.round = mx - 1 then 'نصف النهائي' else 'الجولة ' || r.round end || ': '
      || coalesce(r.ak || ' - ', '') || r.an || ' ' || r.sa || '–' || r.sb || ' ' || coalesce(r.bk || ' - ', '') || r.bn;
  end loop;
  insert into tourney_letters (user_id, tourney_id, title, body) values (null, t.id, 'تقرير بطولة الفرسان', b);
end $$;

-- الرسائل التي كانت تصل من المايستر تصل الآن من قيّم المباريات
do $$ declare f text; src text;
begin
  foreach f in array array['tourney_run', 'tourney_refund_all', 'admin_tourney_action'] loop
    src := pg_get_functiondef(f::regproc);
    src := replace(src, 'perform maester_letter(', 'perform tn_letter(');
    if f = 'tourney_run' and position('tn_report' in src) = 0 then
      src := replace(src, 'فأُلغيت.'');', 'فأُلغيت.''); perform tn_report(t.id);');
      src := replace(src, 'insert into news (body, kind) values (nm || case when g', 'perform tn_report(t.id);' || E'\n  ' || 'insert into news (body, kind) values (nm || case when g');
    end if;
    execute src;
  end loop;
end $$;

create or replace function my_tourney_letters() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', l.id, 'title', l.title, 'body', l.body, 'created_at', l.created_at, 'seen', l.seen) order by l.id desc), '[]'::json)
  from (select * from tourney_letters where user_id = auth.uid() order by id desc limit 50) l $$;
create or replace function mark_tourney_letters_read() returns void language sql security definer set search_path = public as $$
  update tourney_letters set seen = true where user_id = auth.uid() and not seen $$;
create or replace function admin_tourney_reports() returns json language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_agg(json_build_object('id', l.id, 'title', l.title, 'body', l.body, 'created_at', l.created_at, 'seen', l.seen) order by l.id desc), '[]'::json)
    from (select * from tourney_letters where user_id is null order by id desc limit 50) l);
end $$;
grant execute on function my_tourney_letters(), mark_tourney_letters_read(), admin_tourney_reports() to authenticated;

-- تنبيه المايستر بالتقرير الجديد
do $$ declare src text;
begin
  src := pg_get_functiondef('admin_chat_new'::regproc);
  if position('tnrep' in src) = 0 then
    src := replace(src, '''tknight'', (select count(*)', '''tnrep'', (select count(*) from tourney_letters where user_id is null and not seen),' || E'\n    ' || '''tknight'', (select count(*)');
    execute src;
  end if;
  src := pg_get_functiondef('admin_chat_seen'::regproc);
  if position('tnrep' in src) = 0 then
    src := replace(src, 'elsif p_kind = ''all'' then', 'elsif p_kind = ''tnrep'' then update tourney_letters set seen = true where user_id is null and not seen; return;' || E'\n  ' || 'elsif p_kind = ''all'' then');
    execute src;
  end if;
end $$;
select 'تم' as "قيّم المباريات";
