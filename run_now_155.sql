-- مكافأة الإعجاب: يبقى شرطان فقط (المعجب له مقال مقبول، وعدم تكرار إعجابه بالكاتب نفسه في وقت قصير)
-- أُلغي: منع إعجاب أبناء العائلة نفسها، والحد الأقصى للإعجابات المكافأة، واستثناء المايستر الأكبر
do $$
declare d text := pg_get_functiondef('public.likes_after_insert()'::regprocedure); n text;
begin
  n := replace(d, E'  if reader.is_admin then return new; end if;\n', '');
  n := replace(n, 'if not is_writer(reader.id) then return new; end if;', 'if not reader.is_admin and not is_writer(reader.id) then return new; end if;');
  n := regexp_replace(n, E'\\s*if reader\\.family_code is not distinct from author\\.family_code then return new; end if;', '');
  n := regexp_replace(n, E'\\s*if a\\.rewarded_likes >= gs\\(''max_rewarded_likes''\\) then return new; end if;', '');
  if n = d then raise exception 'لم يتغير شيء'; end if;
  execute n;
end $$;
select case when pg_get_functiondef('public.likes_after_insert()'::regprocedure) like '%family_code is not distinct%' then 'لم ينجح' else 'تم' end as "مكافأة الإعجاب";
