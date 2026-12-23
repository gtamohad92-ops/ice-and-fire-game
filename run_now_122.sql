-- رسائل الأسر تنتقل من المحادثات إلى صفحة السجن
create table if not exists capture_letters (id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade,
  body text not null, created_at timestamptz not null default now(), seen boolean not null default false);
create index if not exists capl_user on capture_letters (user_id, id desc);
alter table capture_letters enable row level security;

-- نقل الرسائل السابقة من المحادثات
insert into capture_letters (user_id, body, created_at, seen)
  select to_id, body, created_at, read_at is not null from direct_messages where body like '§cap:%';
delete from direct_messages where body like '§cap:%';

create or replace function cap_letter(p_to uuid, p_k text, c captures, p_other uuid, p_text text) returns void
language plpgsql security definer set search_path = public as $$
declare o profiles; fn text;
begin
  select * into o from profiles where id = p_other;
  select name_ar into fn from families where code = (select family_code from profiles where id = c.captor);
  insert into capture_letters (user_id, body) values (p_to, '§cap:' || json_build_object('k', p_k, 'id', c.id, 'units', c.units, 'ransom', c.ransom, 'other', o.username,
    'family', (select family_code from profiles where id = c.captor), 'prison', 'سجن ' || coalesce(fn, (select username from profiles where id = c.captor)),
    'text', p_text)::text);
end $$;

create or replace function prison_letters() returns json language plpgsql security definer set search_path = public as $$
begin
  return json_build_object('unread', (select count(*) from capture_letters where user_id = auth.uid() and not seen),
    'list', (select coalesce(json_agg(json_build_object('id', l.id, 'at', l.created_at, 'body', l.body, 'seen', l.seen) order by l.id desc), '[]'::json)
      from (select * from capture_letters where user_id = auth.uid() order by id desc limit 30) l));
end $$;
create or replace function prison_letters_seen() returns void language sql security definer set search_path = public as $$
  update capture_letters set seen = true where user_id = auth.uid() and not seen $$;
grant execute on function prison_letters(), prison_letters_seen() to authenticated;

-- رسائل الأسر في لوحة المايستر تُقرأ من مكانها الجديد
do $$ declare src text;
begin
  src := pg_get_functiondef('admin_prisons'::regproc);
  src := replace(src, 'from (select * from direct_messages where body like ''§cap:%'' order by id desc limit 150) d join profiles p on p.id = d.to_id',
                      'from (select id, created_at, body, user_id as to_id from capture_letters order by id desc limit 150) d join profiles p on p.id = d.to_id');
  execute src;
end $$;
select 'تم' as "رسائل السجن";
