-- تقارير الجماعات المرتزقة تصل في محادثة قائد الجيش لا في محادثة المايستر
create table if not exists merc_letters (id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade,
  body text not null, seen boolean not null default false, created_at timestamptz not null default now());
create index if not exists merc_letters_u on merc_letters (user_id, created_at desc);
alter table merc_letters enable row level security;
revoke all on merc_letters from anon, authenticated;

create or replace function merc_letter(p_user uuid, p_body text) returns void language sql security definer set search_path = public as $$
  insert into merc_letters (user_id, body) values (p_user, p_body) $$;
revoke execute on function merc_letter(uuid, text) from public, anon, authenticated;

create or replace function my_merc_letters() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', id, 'body', body, 'seen', seen, 'created_at', created_at) order by created_at desc), '[]'::json)
  from (select * from merc_letters where user_id = auth.uid() order by created_at desc limit 100) x $$;
create or replace function mark_merc_letters_read() returns void language sql security definer set search_path = public as $$
  update merc_letters set seen = true where user_id = auth.uid() and not seen $$;
grant execute on function my_merc_letters(), mark_merc_letters_read() to authenticated;

do $$ declare fn text; src text;
begin
  foreach fn in array array['merc_resolve()', 'admin_merc_launch(integer,jsonb,jsonb)', 'admin_merc_cancel(bigint)'] loop
    src := pg_get_functiondef(fn::regprocedure);
    if position('merc_letter(' in src) = 0 then
      src := replace(src, 'perform maester_letter(', 'perform merc_letter(');
      if position('merc_letter(' in src) = 0 then raise exception 'لم يُعثر على الرسالة في %', fn; end if;
      execute src;
    end if;
  end loop;
end $$;

-- ما وصل سابقاً في محادثة المايستر يُنقل إلى قائد الجيش
insert into merc_letters (user_id, body, seen, created_at)
  select to_id, body, coalesce(read_at is not null, false), created_at from direct_messages where from_id = maester_id() and body like '§merc:%';
delete from direct_messages where from_id = maester_id() and body like '§merc:%';

-- المايستر يرى هذه التقارير في محادثة كل لاعب
create or replace function admin_player_letters(p_player uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_agg(x order by x.created_at), '[]'::json) from (
    select 'tourney' src, title, body, created_at, seen from tourney_letters where user_id = p_player
    union all select 'gold', title, body, created_at, seen from gold_letters where user_id = p_player
    union all select 'war', title, body, created_at, seen from kw_letters where user_id = p_player
    union all select 'merc', 'الجماعات المرتزقة', body, created_at, seen from merc_letters where user_id = p_player
    order by created_at desc limit 300) x);
end $$;

select (select count(*) from merc_letters) as "تقارير الجماعات",
  case when position('merc_letter(' in pg_get_functiondef('merc_resolve()'::regprocedure)) > 0 then 'تم' else 'لا' end as "النقل";
