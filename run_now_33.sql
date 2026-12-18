-- شغّل هذا الملف كاملاً مرة واحدة (الدخول بالبريد الإلكتروني)
-- الخطوة 39: اللاعب يسجّل ويدخل ببريده الحقيقي، والرمزية تبقى معرّفاً داخلياً فقط.
-- وحساب المايستر الأكبر ينتقل إلى البريد maester.mohammed@gmail.com

create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare fn text; fc text; gd text; fam families; n int; mx int; uname text;
begin
  -- حساب المايستر الأكبر: بلا عائلة، ويُنشأ مرة واحدة فقط بالمفتاح السري
  if new.raw_user_meta_data ? 'setup_key' then
    if exists (select 1 from profiles where is_admin) then raise exception 'maester exists'; end if;
    if encode(sha256(convert_to(coalesce(new.raw_user_meta_data->>'setup_key',''), 'UTF8')), 'hex')
       <> 'd7c8266e7cd4d3606e41c6455e5327fb648842116e267389ee609193c11ee1d3' then
      raise exception 'invalid setup key';
    end if;
    insert into profiles (id, username, login_code, is_admin) values (new.id, 'المايستر الأكبر', 'grand_maester', true);
    return new;
  end if;

  fn := trim(new.raw_user_meta_data->>'first_name');
  fc := new.raw_user_meta_data->>'family_code';
  gd := new.raw_user_meta_data->>'gender';
  if gd is null or gd not in ('m','f') then raise exception 'gender required'; end if;
  if fn is null or fn !~ '^[ء-يa-zA-Z]{2,15}$' then raise exception 'invalid first name'; end if;
  select * into fam from families where code = fc for update;
  if not found then raise exception 'family not found'; end if;
  select count(*), coalesce(max(member_no), 0) into n, mx from profiles where family_code = fc;
  if n >= 30 then raise exception 'family full'; end if;
  uname := full_player_name(fn, fam.name_ar);
  if exists (select 1 from profiles where lower(username) = lower(uname)) then raise exception 'name taken'; end if;

  insert into profiles (id, username, first_name, family_code, member_no, login_code, is_admin, gender)
  values (new.id, uname, fn, fc, mx + 1, fc || '_' || (mx + 1), false, gd);
  insert into armies (user_id, unit, quantity) values (new.id, 'peasants', 10);
  return new;
end $$;

-- نقل حساب المايستر إلى بريده الحقيقي (مؤكَّد مباشرة)
do $$
declare aid uuid := (select id from public.profiles where is_admin limit 1);
begin
  if aid is null then return; end if;
  update auth.users set email = 'maester.mohammed@gmail.com' where id = aid;
  begin
    update auth.users set email_confirmed_at = coalesce(email_confirmed_at, now()) where id = aid;
    update auth.identities set identity_data = identity_data || '{"email":"maester.mohammed@gmail.com","email_verified":true}'::jsonb
      where user_id = aid and provider = 'email';
  exception when undefined_table or undefined_column then null;
  end;
end $$;

select email as "بريد المايستر الآن" from auth.users where id = (select id from public.profiles where is_admin limit 1);
