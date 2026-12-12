-- شغّل هذا الملف كاملاً مرة واحدة (كلمة المرور المؤقتة)
-- الخطوة 12: كلمة مرور مؤقتة يضعها المايستر + إلزام اللاعب بتغييرها

alter table profiles add column if not exists must_change_password boolean not null default false;

-- المايستر يعطي لاعباً كلمة مرور مؤقتة (تُولَّد في الخادم وتُعرض للمايستر مرة واحدة)
create or replace function reset_player_password(p_id uuid) returns text
language plpgsql security definer set search_path = public, extensions, auth as $$
declare up text := 'ABCDEFGHJKLMNPQRSTUVWXYZ'; lo text := 'abcdefghjkmnpqrstuvwxyz'; dg text := '23456789'; sy text := '#*_@!';
        pw text; i int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if exists (select 1 from public.profiles where id = p_id and is_admin) then raise exception 'لا يمكن تطبيقها على المايستر'; end if;
  if not exists (select 1 from public.profiles where id = p_id) then raise exception 'اللاعب غير موجود'; end if;
  pw := substr(up, 1 + floor(random() * length(up))::int, 1);
  for i in 1..4 loop pw := pw || substr(lo, 1 + floor(random() * length(lo))::int, 1); end loop;
  for i in 1..3 loop pw := pw || substr(dg, 1 + floor(random() * length(dg))::int, 1); end loop;
  pw := pw || substr(sy, 1 + floor(random() * length(sy))::int, 1);
  update auth.users set encrypted_password = crypt(pw, gen_salt('bf')) where id = p_id;
  update public.profiles set must_change_password = true where id = p_id;
  return pw;
end $$;
grant execute on function reset_player_password(uuid) to authenticated;

-- اللاعب يبلغ أنه غيّر كلمة مروره
create or replace function password_changed() returns void
language sql security definer set search_path = public as $$
  update profiles set must_change_password = false where id = auth.uid()
$$;
grant execute on function password_changed() to authenticated;
