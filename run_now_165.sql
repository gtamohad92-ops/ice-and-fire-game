-- لوحة المايستر: العرش ويد الملك والمجلس الصغير، مع تنبيه عند تعيين اليد أو إعفائها
create table if not exists king_hand_log (id bigserial primary key, king uuid, hand uuid, action text, created_at timestamptz default now());
alter table king_hand_log enable row level security;

create or replace function king_hand_logger() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.hand is distinct from old.hand then
    insert into king_hand_log (king, hand, action) values (new.king, coalesce(new.hand, old.hand), case when new.hand is null then 'clear' else 'set' end);
  end if;
  return new;
end $$;
drop trigger if exists trg_king_hand_log on king_hand;
create trigger trg_king_hand_log after update on king_hand for each row execute function king_hand_logger();

create or replace function admin_court() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'king', (select json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code, 'family', f.name_ar, 'influence', p.influence, 'since', m.crowned_at)
             from court_meta m join profiles p on p.id = m.king left join families f on f.code = p.family_code where m.k = 1 and m.king = king_id()),
    'hand', (select json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code, 'family', f.name_ar, 'at', h.at)
             from king_hand h join profiles p on p.id = h.hand left join families f on f.code = p.family_code where h.k = 1 and h.king = king_id()),
    'council', (select coalesce(json_agg(json_build_object('rank', c.rank, 'title', c.title, 'name', c.name, 'family_code', c.family_code, 'family', c.family_name) order by c.rank), '[]'::json) from small_council() c),
    'log', (select coalesce(json_agg(json_build_object('action', l.action, 'king', pk.username, 'hand', ph.username, 'at', l.created_at) order by l.id desc), '[]'::json)
            from (select * from king_hand_log order by id desc limit 30) l left join profiles pk on pk.id = l.king left join profiles ph on ph.id = l.hand));
end $$;
grant execute on function admin_court() to authenticated;

do $$ declare src text;
begin
  src := pg_get_functiondef('admin_chat_new'::regproc);
  if position('''court''' in src) = 0 then
    src := replace(src, '''tknight'', (select count(*)', '''court'', (select count(*) from king_hand_log l where l.created_at > greatest(base, coalesce((select seen_at from admin_seen where k = ''court''), base))),' || E'\n    ' || '''tknight'', (select count(*)');
    execute src;
  end if;
  src := pg_get_functiondef('admin_chat_seen'::regproc);
  if position('''court''' in src) = 0 then
    src := replace(src, '''prison'', ''tknight''', '''prison'', ''tknight'', ''court''');
    execute src;
  end if;
end $$;
select 'تم' as "لوحة العرش";
