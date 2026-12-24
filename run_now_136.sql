-- حماية اللاعب الجديد تنتهي فور أن يهاجم أحداً
-- (آمن لإعادة التشغيل)

-- 1) اللاعب محمي ما دام جديداً ولم يهاجم أحداً بعد
create or replace function is_protected(p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles p
                 where p.id = p_user
                   and p.created_at > now() - make_interval(days => gs('protect_days')::int))
     and not exists (select 1 from battles b where b.attacker_id = p_user)
$$;
revoke execute on function is_protected(uuid) from public, anon;
grant execute on function is_protected(uuid) to authenticated;

-- 2) الهجوم على لاعب يستعمل الشرط الجديد
do $$
declare src text;
begin
  src := pg_get_functiondef('public.attack_player(uuid)'::regprocedure);
  src := replace(src,
    'if tgt.created_at > now() - make_interval(days => gs(''protect_days'')::int) then',
    'if is_protected(tgt.id) then');
  if position('is_protected(tgt.id)' in src) = 0 then
    raise exception 'لم يُعثر على شرط الحماية في attack_player';
  end if;
  execute src;
end $$;

-- 3) قائمة الأهداف في صفحة المعارك تعرض الحماية بالشرط نفسه
create or replace function battle_targets() returns table(id uuid, username text, family text, region text, defense bigint, protected boolean)
language sql security definer stable set search_path = public as $$
  select p.id, p.username, f.name_ar, f.region,
         (round((army_power(p.id)).def / 10.0) * 10)::bigint,
         is_protected(p.id)
  from profiles p left join families f on f.code = p.family_code
  where not p.is_admin and p.id <> auth.uid()
    and p.family_code is distinct from (select family_code from profiles where id = auth.uid())
  order by 5 desc
  limit 200
$$;
grant execute on function battle_targets() to authenticated;

select 'تم: الحماية تنتهي عند أول هجوم' as "النتيجة";
