-- نقل لاعب من عائلة إلى أخرى (من بطاقة اللاعب في لوحة المايستر)
create or replace function admin_family_slots() returns table (code text, name_ar text, region text, active int, mx int)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select f.code, f.name_ar, f.region, family_active_count(f.code)::int, gs('family_max')::int from families f order by f.sort, f.name_ar;
end $$;

create or replace function admin_change_family(p_user uuid, p_family text) returns text
language plpgsql security definer set search_path = public as $$
declare p profiles; nf families; ofam families; mx int; newname text; oldauto text; n int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into p from profiles where id = p_user for update;
  if not found or p.is_admin then raise exception 'اللاعب غير موجود'; end if;
  if p.family_code = p_family then raise exception 'اللاعب في هذه العائلة أصلاً'; end if;
  select * into nf from families where code = p_family for update;
  if not found then raise exception 'العائلة غير موجودة'; end if;
  select * into ofam from families where code = p.family_code;
  n := family_active_count(p_family);
  if n >= gs('family_max') then raise exception 'عائلة % ممتلئة (% من %)', nf.name_ar, n, gs('family_max')::int; end if;
  -- الاسم: يتغير لقب العائلة إن كان الاسم بصيغته المعتادة، ويبقى الاسم المخصص كما هو
  oldauto := case when ofam.code is not null then full_player_name(p.first_name, ofam.name_ar) end;
  if p.first_name is not null and (oldauto is null or p.username = oldauto) then newname := full_player_name(p.first_name, nf.name_ar); else newname := p.username; end if;
  if exists (select 1 from profiles where lower(username) = lower(newname) and id <> p.id) then
    raise exception 'يوجد في % لاعب اسمه «%». غيّر اسمه الأول أولاً ثم انقله', nf.name_ar, newname; end if;
  select coalesce(max(member_no), 0) into mx from profiles where family_code = p_family;
  update profiles set family_code = p_family, username = newname, member_no = mx + 1, login_code = p_family || '_' || (mx + 1) where id = p.id;
  -- ما كان له في عائلته القديمة
  update castles set holder_id = null where holder_id = p.id;
  delete from family_heads where id = p.id;
  if to_regclass('public.family_head_override') is not null then execute 'delete from family_head_override where user_id = $1' using p.id; end if;
  if to_regclass('public.family_head_bans') is not null then execute 'delete from family_head_bans where user_id = $1' using p.id; end if;
  if to_regclass('public.alliance_members') is not null then execute 'delete from alliance_members where user_id = $1' using p.id; end if;
  delete from alliance_reads where user_id = p.id;
  begin perform refresh_region_lords(); exception when others then null; end;
  perform maester_letter(p.id, 'نقلك المايستر الأكبر من ' || coalesce(ofam.name_ar, 'عائلتك') || ' إلى ' || nf.name_ar || '. ' ||
    case when newname <> p.username then 'صار اسمك ' || newname || '، ' else '' end ||
    'ومنذ اليوم أنت من أبناء ' || nf.name_ar || '، وتحمل رايتها، ويجمعك بأهلها تحالفهم وقلاعهم.');
  insert into activity_log (user_id, user_name, kind, body) values (auth.uid(), 'المايستر الأكبر', 'admin',
    'نقل ' || p.username || ' من ' || coalesce(ofam.name_ar, '—') || ' إلى ' || nf.name_ar || case when newname <> p.username then ' (صار اسمه ' || newname || ')' else '' end);
  return newname;
end $$;
grant execute on function admin_family_slots(), admin_change_family(uuid, text) to authenticated;
select 'تم' as "نقل اللاعبين بين العائلات";
