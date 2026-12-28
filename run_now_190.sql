-- إقفال كتابة المقالات
create table if not exists writing_lock (id int primary key default 1 check (id = 1), locked boolean not null default false, note text, at timestamptz not null default now());
insert into writing_lock (id) values (1) on conflict do nothing;
alter table writing_lock enable row level security;
revoke all on writing_lock from anon, authenticated;

create or replace function writing_lock_info() returns json language sql stable security definer set search_path = public as $$
  select json_build_object('locked', locked, 'note', note, 'at', at) from writing_lock where id = 1 $$;
grant execute on function writing_lock_info() to anon, authenticated;

create or replace function admin_writing_lock(p_lock boolean, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare w writing_lock;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into w from writing_lock where id = 1 for update;
  if w.locked = p_lock then raise exception '%', case when p_lock then 'الكتابة مقفلة من قبل' else 'الكتابة مفتوحة من قبل' end; end if;
  update writing_lock set locked = p_lock, note = case when p_lock then nullif(trim(coalesce(p_note, '')), '') end, at = now() where id = 1;
  if p_lock then
    insert into messages (title, body, sender) values ('إقفال كتابة المقالات',
      'السيدات والسادة في ممالك وستروس السبع،' || chr(10) || chr(10) || 'أُقفلت كتابة المقالات حتى إشعار آخر.' ||
      case when nullif(trim(coalesce(p_note, '')), '') is not null then chr(10) || chr(10) || trim(p_note) else '' end , 'maester');
  end if;
end $$;
grant execute on function admin_writing_lock(boolean, text) to authenticated;

-- يُرفض أي مقال جديد ما دامت الكتابة مقفلة (يعمل قبل حساب المكافأة)
create or replace function articles_writing_lock() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (select locked from writing_lock where id = 1) and not coalesce((select is_admin from profiles where id = new.author_id), false) then
    raise exception 'كتابة المقالات مقفلة الآن بأمر المايستر الأكبر';
  end if;
  return new;
end $$;
drop trigger if exists trg_articles_aa_lock on articles;
create trigger trg_articles_aa_lock before insert on articles for each row execute function articles_writing_lock();

select case when locked then 'مقفلة' else 'مفتوحة' end as "كتابة المقالات الآن" from writing_lock;
