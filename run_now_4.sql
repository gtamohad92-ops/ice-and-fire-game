-- شغّل هذا الملف كاملاً مرة واحدة (جنس اللاعب)
-- الخطوة 10: جنس اللاعب (ذكر / أنثى)

alter table profiles add column if not exists gender text check (gender in ('m','f'));
grant select (gender) on profiles to anon, authenticated;

create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare fn text; fc text; gd text; fam families; n int; mx int; uname text;
begin
  -- حساب المايستر الأكبر: بلا عائلة، ويُنشأ مرة واحدة فقط
  if lower(new.email) = 'grand_maester@players.ice-and-fire-game.app' then
    if exists (select 1 from profiles where is_admin) then raise exception 'maester exists'; end if;
    -- مفتاح سري يعرفه المايستر وحده (المخزّن هنا بصمته فقط، لا المفتاح نفسه)
    if encode(sha256(convert_to(coalesce(new.raw_user_meta_data->>'setup_key',''), 'UTF8')), 'hex')
       <> 'd7c8266e7cd4d3606e41c6455e5327fb648842116e267389ee609193c11ee1d3' then
      raise exception 'invalid setup key';
    end if;
    insert into profiles (id, username, login_code, is_admin)
    values (new.id, 'المايستر الأكبر', 'grand_maester', true);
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
  if lower(new.email) <> fc || '_' || (mx + 1) || '@players.ice-and-fire-game.app' then raise exception 'code changed'; end if;

  insert into profiles (id, username, first_name, family_code, member_no, login_code, is_admin, gender)
  values (new.id, uname, fn, fc, mx + 1, fc || '_' || (mx + 1), false, gd);
  insert into armies (user_id, unit, quantity) values (new.id, 'peasants', 10);
  return new;
end $$;


-- قائمة اللاعبين للمايستر مع الجنس
drop function if exists admin_players();
create or replace function admin_players() returns table(
  id uuid, username text, gender text, family text, region text, login_code text,
  articles int, words bigint, treasury_stars bigint, created_at timestamptz)
language plpgsql security definer stable set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    select p.id, p.username, p.gender, f.name_ar, f.region, p.login_code,
           count(a.id)::int, coalesce(sum(a.word_count), 0)::bigint, p.treasury_stars, p.created_at
    from profiles p
    left join families f on f.code = p.family_code
    left join articles a on a.author_id = p.id and a.status = 'approved'
    where not p.is_admin
    group by p.id, f.name_ar, f.region
    order by p.created_at desc;
end $$;
grant execute on function admin_players() to authenticated;
