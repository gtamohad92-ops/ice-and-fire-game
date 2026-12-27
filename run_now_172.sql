-- تجميد اللاعب: لا يكتب المقالات، ويبقى يلعب كل شيء آخر
alter table profiles add column if not exists write_ban_until timestamptz;

create or replace function admin_write_ban(p_player uuid, p_days int, p_note text default null) returns timestamptz
language plpgsql security definer set search_path = public as $$
declare p profiles; u timestamptz; k text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into p from profiles where id = p_player for update;
  if not found or p.is_admin then raise exception 'اللاعب غير موجود'; end if;
  k := case when p.gender = 'f' then 'كِ' else 'ك' end;
  if coalesce(p_days, 0) <= 0 then
    if p.write_ban_until is null or p.write_ban_until < now() then raise exception 'اللاعب غير مجمّد'; end if;
    update profiles set write_ban_until = null where id = p_player;
    perform maester_letter(p_player, 'رُفع التجميد عن حساب' || k || '، فتستطيع' || case when p.gender = 'f' then 'ين' else '' end || ' كتابة المقالات من جديد.');
    return null;
  end if;
  u := case when p_days >= 3650 then 'infinity'::timestamptz else now() + make_interval(days => p_days) end;
  update profiles set write_ban_until = u where id = p_player;
  perform maester_letter(p_player, 'جُمّد حساب' || k || ' في كتابة المقالات ' ||
    case when p_days >= 3650 then 'حتى إشعار آخر' else 'حتى ' || ar_when(u) end ||
    '، فلا تُقبل من' || k || ' مقالات جديدة، ويبقى ل' || k || ' كل ما سوى ذلك في اللعبة.' ||
    case when nullif(trim(coalesce(p_note, '')), '') is not null then chr(10) || chr(10) || trim(p_note) else '' end);
  return u;
end $$;
grant execute on function admin_write_ban(uuid, int, text) to authenticated;

create or replace function articles_write_ban() returns trigger language plpgsql security definer set search_path = public as $$
declare u timestamptz;
begin
  select write_ban_until into u from profiles where id = new.author_id;
  if u is not null and u > now() then
    raise exception 'حسابك مجمّد في كتابة المقالات %', case when u = 'infinity'::timestamptz then 'حتى إشعار آخر' else 'حتى ' || ar_when(u) end;
  end if;
  return new;
end $$;
drop trigger if exists trg_articles_write_ban on articles;
create trigger trg_articles_write_ban before insert on articles for each row execute function articles_write_ban();
select 'تم' as "تجميد اللاعب";
