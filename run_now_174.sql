-- سادة الممالك: أراضي التاج لها سيد كبقية الممالك، والملك لا يكون سيد مملكة ما دام على العرش
do $$
declare d text := pg_get_functiondef('public.refresh_region_lords()'::regprocedure); n text;
begin
  n := d;
  if position('<> ''أراضي التاج''' in n) > 0 then
    n := regexp_replace(n, 'and f\.region <> ''أراضي التاج''', 'and p.id is distinct from king_id()');
  elsif position('where not p.is_admin and not p.banned and p.id is distinct from king_id()) x' in n) = 0 then
    n := regexp_replace(n, '(from profiles p join families f on f\.code = p\.family_code cross join lateral army_power\(p\.id\) ap\s+where not p\.is_admin and not p\.banned)', '\1 and p.id is distinct from king_id()');
  end if;
  if n = d then raise notice 'لا تغيير'; else execute n; end if;
end $$;
select refresh_region_lords();
select 'تم' as "سادة الممالك",
  (select string_agg(l.region || ': ' || p.username, '، ' order by l.region) from region_lords l join profiles p on p.id = l.id) as "سادة الممالك الآن";
